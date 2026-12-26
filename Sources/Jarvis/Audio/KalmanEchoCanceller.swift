import Accelerate
import Foundation
import os

/// Zero-download partitioned-block frequency-domain Kalman acoustic echo canceller (PFDAF).
/// Runs purely in Swift + Accelerate on 16 kHz audio: 256-sample (16 ms) hop, 512-point FFT
/// (50% overlap-save), 12 partitions (192 ms room impulse coverage).
public final class KalmanEchoCanceller: @unchecked Sendable {
    public static let sampleRate: Int = 16_000

    public let hopSize: Int
    public let fftSize: Int
    public let halfBins: Int
    public let partitions: Int

    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private let lock = OSAllocatedUnfairLock()

    // Overlap-save history buffers
    private var prevRef: [Float]
    private var xHistReal: [[Float]]
    private var xHistImag: [[Float]]
    private var head: Int = 0
    private var constrainIndex: Int = 0

    // Adaptive filter weights and diagonal Kalman error covariance
    private var wReal: [[Float]]
    private var wImag: [[Float]]
    private var covP: [[Float]]
    private var noiseR: [Float]

    // Streaming remainder queues for arbitrary-length process(mic:ref:) calls
    private var micQueue: [Float] = []
    private var refQueue: [Float] = []

    // Scratch buffers to avoid per-block heap allocations
    private var refWindow: [Float]
    private var yReal: [Float]
    private var yImag: [Float]
    private var timeScratch: [Float]
    private var errWindow: [Float]
    private var eReal: [Float]
    private var eImag: [Float]
    private var sDenom: [Float]
    private var wTimeScratch: [Float]
    private var wRealScratch: [Float]
    private var wImagScratch: [Float]

    // Kalman tuning constants
    private let processNoiseQ: Float = 1e-6
    private let minCovarianceP: Float = 1e-7
    private let maxCovarianceP: Float = 1.0
    private let rSmoothBeta: Float = 0.90
    private let minNoiseR: Float = 1e-6
    private let eps: Float = 1e-8

    public init(partitions: Int = 12, hopSize: Int = 256) {
        precondition(hopSize > 0 && (hopSize & (hopSize - 1)) == 0, "hopSize must be a power of 2")
        precondition(partitions >= 1, "partitions must be >= 1")
        self.hopSize = hopSize
        self.fftSize = hopSize * 2
        self.halfBins = hopSize // vDSP_fft_zrip stores N/2 packed real/imag pairs
        self.partitions = partitions
        self.log2n = vDSP_Length(Int(log2(Double(fftSize))))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("Failed to create vDSP FFTSetup for size \(fftSize)")
        }
        self.fftSetup = setup

        let zeroHalf = [Float](repeating: 0, count: halfBins)
        self.prevRef = [Float](repeating: 0, count: hopSize)
        self.xHistReal = Array(repeating: zeroHalf, count: partitions)
        self.xHistImag = Array(repeating: zeroHalf, count: partitions)
        self.wReal = Array(repeating: zeroHalf, count: partitions)
        self.wImag = Array(repeating: zeroHalf, count: partitions)
        self.covP = Array(repeating: [Float](repeating: 0.1, count: halfBins), count: partitions)
        self.noiseR = [Float](repeating: 1e-4, count: halfBins)

        self.refWindow = [Float](repeating: 0, count: fftSize)
        self.yReal = zeroHalf
        self.yImag = zeroHalf
        self.timeScratch = [Float](repeating: 0, count: fftSize)
        self.errWindow = [Float](repeating: 0, count: fftSize)
        self.eReal = zeroHalf
        self.eImag = zeroHalf
        self.sDenom = zeroHalf
        self.wTimeScratch = [Float](repeating: 0, count: fftSize)
        self.wRealScratch = zeroHalf
        self.wImagScratch = zeroHalf
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    public func reset() {
        lock.withLock {
            prevRef.replaceSubrange(0..<hopSize, with: repeatElement(0, count: hopSize))
            head = 0
            constrainIndex = 0
            for p in 0..<partitions {
                for k in 0..<halfBins {
                    xHistReal[p][k] = 0
                    xHistImag[p][k] = 0
                    wReal[p][k] = 0
                    wImag[p][k] = 0
                    covP[p][k] = 0.1
                }
            }
            for k in 0..<halfBins {
                noiseR[k] = 1e-4
            }
            micQueue.removeAll(keepingCapacity: true)
            refQueue.removeAll(keepingCapacity: true)
        }
    }

    /// Mixes stereo reference channels into a mono signal (sum average).
    public static func mixReference(left: [Float], right: [Float]) -> [Float] {
        let count = min(left.count, right.count)
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        vDSP_vadd(left, 1, right, 1, &out, 1, vDSP_Length(count))
        var half: Float = 0.5
        vDSP_vsmul(out, 1, &half, &out, 1, vDSP_Length(count))
        return out
    }

    /// Estimates speaker-to-microphone delay (in samples, within 0...maxLag) using GCC-PHAT
    /// whitened cross-correlation.
    public static func estimateDelaySamples(mic: [Float], ref: [Float], maxLag: Int = 4800) -> Int {
        let n = min(mic.count, ref.count)
        guard n >= 256, maxLag > 0 else { return 0 }
        let clampedMaxLag = min(maxLag, n - 1)
        var fftLen = 1
        while fftLen < n * 2 { fftLen <<= 1 }
        let log2n = vDSP_Length(Int(log2(Double(fftLen))))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return 0 }
        defer { vDSP_destroy_fftsetup(setup) }

        let half = fftLen / 2
        var micPad = [Float](repeating: 0, count: fftLen)
        var refPad = [Float](repeating: 0, count: fftLen)
        micPad.replaceSubrange(0..<n, with: mic.prefix(n))
        refPad.replaceSubrange(0..<n, with: ref.prefix(n))

        var mR = [Float](repeating: 0, count: half)
        var mI = [Float](repeating: 0, count: half)
        var rR = [Float](repeating: 0, count: half)
        var rI = [Float](repeating: 0, count: half)
        forwardRealFFT(input: micPad, outReal: &mR, outImag: &mI, setup: setup, log2n: log2n)
        forwardRealFFT(input: refPad, outReal: &rR, outImag: &rI, setup: setup, log2n: log2n)

        var gR = [Float](repeating: 0, count: half)
        var gI = [Float](repeating: 0, count: half)
        let eps: Float = 1e-10
        // DC and Nyquist are packed in index 0 as real components
        let dc = mR[0] * rR[0]
        gR[0] = dc / (abs(dc) + eps)
        let ny = mI[0] * rI[0]
        gI[0] = ny / (abs(ny) + eps)
        for k in 1..<half {
            let re = mR[k] * rR[k] + mI[k] * rI[k]
            let im = mI[k] * rR[k] - mR[k] * rI[k]
            let mag = sqrtf(re * re + im * im) + eps
            gR[k] = re / mag
            gI[k] = im / mag
        }

        var corr = [Float](repeating: 0, count: fftLen)
        inverseRealFFT(inReal: &gR, inImag: &gI, output: &corr, setup: setup, log2n: log2n)

        var bestLag = 0
        var bestVal: Float = -Float.greatestFiniteMagnitude
        for lag in 0...clampedMaxLag {
            if corr[lag] > bestVal {
                bestVal = corr[lag]
                bestLag = lag
            }
        }
        return bestLag
    }

    /// Processes an arbitrary-length streaming chunk, emitting complete hop-sized cancelled blocks.
    public func process(mic: [Float], ref: [Float]) -> [Float] {
        let count = min(mic.count, ref.count)
        guard count > 0 else { return [] }
        return lock.withLock {
            micQueue.append(contentsOf: mic.prefix(count))
            refQueue.append(contentsOf: ref.prefix(count))
            var output: [Float] = []
            while micQueue.count >= hopSize && refQueue.count >= hopSize {
                let mBlock = Array(micQueue.prefix(hopSize))
                let rBlock = Array(refQueue.prefix(hopSize))
                micQueue.removeFirst(hopSize)
                refQueue.removeFirst(hopSize)
                output.append(contentsOf: processBlockLocked(mic: mBlock, ref: rBlock))
            }
            return output
        }
    }

    /// Processes exactly `hopSize` mono 16 kHz mic and reference samples.
    public func processBlock(mic: [Float], ref: [Float]) -> [Float] {
        lock.withLock {
            processBlockLocked(mic: mic, ref: ref)
        }
    }

    private func processBlockLocked(mic: [Float], ref: [Float]) -> [Float] {
        let mCount = min(mic.count, hopSize)
        let rCount = min(ref.count, hopSize)

        // 1. Build 512-sample overlap-save reference window: [prevRef(256), ref(256)]
        for i in 0..<hopSize {
            refWindow[i] = prevRef[i]
            let rv = i < rCount ? ref[i] : 0
            refWindow[hopSize + i] = rv
            prevRef[i] = rv
        }

        // Advance ring head so xHist[head] holds newest reference partition
        head = (head + partitions - 1) % partitions
        Self.forwardRealFFT(
            input: refWindow,
            outReal: &xHistReal[head],
            outImag: &xHistImag[head],
            setup: fftSetup,
            log2n: log2n
        )

        // 2. Predict echo spectrum Y[k] = sum_p W[p][k] * X_p[k] using Accelerate vDSP_zvma
        let nBins = vDSP_Length(halfBins - 1)
        yReal.withUnsafeMutableBufferPointer { yr in
            yImag.withUnsafeMutableBufferPointer { yi in
                vDSP_vclr(yr.baseAddress!, 1, vDSP_Length(halfBins))
                vDSP_vclr(yi.baseAddress!, 1, vDSP_Length(halfBins))
                var yDC: Float = 0
                var yNY: Float = 0
                for p in 0..<partitions {
                    let xIdx = (head + p) % partitions
                    wReal[p].withUnsafeBufferPointer { wr in
                        wImag[p].withUnsafeBufferPointer { wi in
                            xHistReal[xIdx].withUnsafeBufferPointer { xr in
                                xHistImag[xIdx].withUnsafeBufferPointer { xi in
                                    yDC += wr[0] * xr[0]
                                    yNY += wi[0] * xi[0]
                                    var wS = DSPSplitComplex(realp: UnsafeMutablePointer(mutating: wr.baseAddress! + 1), imagp: UnsafeMutablePointer(mutating: wi.baseAddress! + 1))
                                    var xS = DSPSplitComplex(realp: UnsafeMutablePointer(mutating: xr.baseAddress! + 1), imagp: UnsafeMutablePointer(mutating: xi.baseAddress! + 1))
                                    var yS = DSPSplitComplex(realp: yr.baseAddress! + 1, imagp: yi.baseAddress! + 1)
                                    vDSP_zvma(&wS, 1, &xS, 1, &yS, 1, &yS, 1, nBins)
                                }
                            }
                        }
                    }
                }
                yr[0] = yDC
                yi[0] = yNY
            }
        }

        // 3. Inverse FFT and take valid second half [hopSize..<fftSize]
        Self.inverseRealFFT(inReal: &yReal, inImag: &yImag, output: &timeScratch, setup: fftSetup, log2n: log2n)
        var out = [Float](repeating: 0, count: hopSize)
        vDSP_vclr(&errWindow, 1, vDSP_Length(hopSize))
        mic.withUnsafeBufferPointer { mp in
            timeScratch.withUnsafeBufferPointer { tp in
                out.withUnsafeMutableBufferPointer { op in
                    errWindow.withUnsafeMutableBufferPointer { ep in
                        let valid = vDSP_Length(mCount)
                        vDSP_vsub(tp.baseAddress! + hopSize, 1, mp.baseAddress!, 1, op.baseAddress!, 1, valid)
                        memcpy(ep.baseAddress! + hopSize, op.baseAddress!, mCount * MemoryLayout<Float>.stride)
                    }
                }
            }
        }

        // 4. Forward FFT of zero-padded error signal
        Self.forwardRealFFT(input: errWindow, outReal: &eReal, outImag: &eImag, setup: fftSetup, log2n: log2n)

        // 5. Update residual noise estimate R[k] and compute total predicted variance S[k] via vDSP
        let beta = rSmoothBeta
        let oneMinusBeta = 1.0 - beta
        let minR = minNoiseR
        let epsLocal = eps
        eReal.withUnsafeBufferPointer { er in
            eImag.withUnsafeBufferPointer { ei in
                noiseR.withUnsafeMutableBufferPointer { nr in
                    sDenom.withUnsafeMutableBufferPointer { sd in
                        let ePow0 = max(er[0] * er[0], ei[0] * ei[0])
                        nr[0] = max(minR, beta * nr[0] + oneMinusBeta * ePow0)
                        sd[0] = nr[0] + epsLocal
                        var eS = DSPSplitComplex(
                            realp: UnsafeMutablePointer(mutating: er.baseAddress! + 1),
                            imagp: UnsafeMutablePointer(mutating: ei.baseAddress! + 1)
                        )
                        // Reuse wTimeScratch[0..<halfBins] for power vector
                        wTimeScratch.withUnsafeMutableBufferPointer { powPtr in
                            vDSP_zvmags(&eS, 1, powPtr.baseAddress! + 1, 1, nBins)
                            var bVar = beta
                            var obVar = oneMinusBeta
                            var minRVar = minR
                            var maxRVar = Float.greatestFiniteMagnitude
                            var epsVar = epsLocal
                            vDSP_vsmul(nr.baseAddress! + 1, 1, &bVar, nr.baseAddress! + 1, 1, nBins)
                            vDSP_vsma(powPtr.baseAddress! + 1, 1, &obVar, nr.baseAddress! + 1, 1, nr.baseAddress! + 1, 1, nBins)
                            vDSP_vclip(nr.baseAddress! + 1, 1, &minRVar, &maxRVar, nr.baseAddress! + 1, 1, nBins)
                            vDSP_vsadd(nr.baseAddress! + 1, 1, &epsVar, sd.baseAddress! + 1, 1, nBins)

                            for p in 0..<partitions {
                                let xIdx = (head + p) % partitions
                                covP[p].withUnsafeBufferPointer { cp in
                                    xHistReal[xIdx].withUnsafeBufferPointer { xr in
                                        xHistImag[xIdx].withUnsafeBufferPointer { xi in
                                            sd[0] += cp[0] * max(xr[0] * xr[0], xi[0] * xi[0])
                                            var xS = DSPSplitComplex(
                                                realp: UnsafeMutablePointer(mutating: xr.baseAddress! + 1),
                                                imagp: UnsafeMutablePointer(mutating: xi.baseAddress! + 1)
                                            )
                                            vDSP_zvmags(&xS, 1, powPtr.baseAddress! + 1, 1, nBins)
                                            vDSP_vma(cp.baseAddress! + 1, 1, powPtr.baseAddress! + 1, 1, sd.baseAddress! + 1, 1, sd.baseAddress! + 1, 1, nBins)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 6. Partitioned Kalman weight & covariance update (vectorized with vDSP)
        let overlapGain: Float = 0.5
        let qLocal = processNoiseQ
        let minP = minCovarianceP
        let maxP = maxCovarianceP
        var oneVar: Float = 1.0
        var negOverlap: Float = -overlapGain
        var qVar = qLocal
        var minPVar = minP
        var maxPVar = maxP
        // Precompute invS = 1 / sDenom once per block in wTimeScratch[0..<halfBins]
        // and real/imag scratch for P/S * E in yReal/yImag
        wTimeScratch.withUnsafeMutableBufferPointer { invSPtr in
            sDenom.withUnsafeBufferPointer { sd in
                vDSP_svdiv(&oneVar, sd.baseAddress!, 1, invSPtr.baseAddress!, 1, vDSP_Length(halfBins))
            }
            let invS0 = invSPtr[0]
            let er0 = eReal[0]
            let ei0 = eImag[0]
            eReal.withUnsafeBufferPointer { er in
                eImag.withUnsafeBufferPointer { ei in
                    yReal.withUnsafeMutableBufferPointer { peR in
                        yImag.withUnsafeMutableBufferPointer { peI in
                            // Precompute E / S once per block
                            vDSP_vmul(er.baseAddress! + 1, 1, invSPtr.baseAddress! + 1, 1, peR.baseAddress! + 1, 1, nBins)
                            vDSP_vmul(ei.baseAddress! + 1, 1, invSPtr.baseAddress! + 1, 1, peI.baseAddress! + 1, 1, nBins)
                            for p in 0..<partitions {
                                let xIdx = (head + p) % partitions
                                wReal[p].withUnsafeMutableBufferPointer { wr in
                                    wImag[p].withUnsafeMutableBufferPointer { wi in
                                        covP[p].withUnsafeMutableBufferPointer { cp in
                                            xHistReal[xIdx].withUnsafeBufferPointer { xr in
                                                xHistImag[xIdx].withUnsafeBufferPointer { xi in
                                                    let p0 = cp[0]
                                                    let kDC = p0 * xr[0] * invS0
                                                    let kNY = p0 * xi[0] * invS0
                                                    wr[0] += kDC * er0
                                                    wi[0] += kNY * ei0
                                                    let meanKX0 = 0.5 * (kDC * xr[0] + kNY * xi[0])
                                                    let nextP0 = (1.0 - overlapGain * meanKX0) * p0 + qLocal
                                                    cp[0] = nextP0 < minP ? minP : (nextP0 > maxP ? maxP : nextP0)

                                                    // gainScale = P / S; W += conj(X) * (E/S) * P
                                                    // Use vDSP_zvcmul: (E/S) * conj(X) -> wRealScratch/wImagScratch
                                                    var esS = DSPSplitComplex(realp: peR.baseAddress! + 1, imagp: peI.baseAddress! + 1)
                                                    var xS = DSPSplitComplex(
                                                        realp: UnsafeMutablePointer(mutating: xr.baseAddress! + 1),
                                                        imagp: UnsafeMutablePointer(mutating: xi.baseAddress! + 1)
                                                    )
                                                    wRealScratch.withUnsafeMutableBufferPointer { tr in
                                                        wImagScratch.withUnsafeMutableBufferPointer { ti in
                                                            var tS = DSPSplitComplex(realp: tr.baseAddress! + 1, imagp: ti.baseAddress! + 1)
                                                            vDSP_zvmul(&xS, 1, &esS, 1, &tS, 1, nBins, -1)
                                                            vDSP_vma(cp.baseAddress! + 1, 1, tr.baseAddress! + 1, 1, wr.baseAddress! + 1, 1, wr.baseAddress! + 1, 1, nBins)
                                                            vDSP_vma(cp.baseAddress! + 1, 1, ti.baseAddress! + 1, 1, wi.baseAddress! + 1, 1, wi.baseAddress! + 1, 1, nBins)
                                                            // P = clamp(P * (1 - 0.5 * P * |X|^2 / S) + Q)
                                                            vDSP_zvmags(&xS, 1, tr.baseAddress! + 1, 1, nBins)
                                                            vDSP_vmul(tr.baseAddress! + 1, 1, invSPtr.baseAddress! + 1, 1, tr.baseAddress! + 1, 1, nBins)
                                                            vDSP_vmul(tr.baseAddress! + 1, 1, cp.baseAddress! + 1, 1, tr.baseAddress! + 1, 1, nBins)
                                                            vDSP_vsmsa(tr.baseAddress! + 1, 1, &negOverlap, &oneVar, tr.baseAddress! + 1, 1, nBins)
                                                            vDSP_vma(cp.baseAddress! + 1, 1, tr.baseAddress! + 1, 1, &qVar, 0, cp.baseAddress! + 1, 1, nBins)
                                                            vDSP_vclip(cp.baseAddress! + 1, 1, &minPVar, &maxPVar, cp.baseAddress! + 1, 1, nBins)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Alias-free gradient constraint amortized round-robin (2 partitions per block) for ultra-low CPU
        for _ in 0..<2 {
            let p = constrainIndex
            constrainIndex = (constrainIndex + 1) % partitions
            wRealScratch = wReal[p]
            wImagScratch = wImag[p]
            Self.inverseRealFFT(inReal: &wRealScratch, inImag: &wImagScratch, output: &wTimeScratch, setup: fftSetup, log2n: log2n)
            wTimeScratch.withUnsafeMutableBufferPointer { wt in
                vDSP_vclr(wt.baseAddress! + hopSize, 1, vDSP_Length(hopSize))
            }
            Self.forwardRealFFT(input: wTimeScratch, outReal: &wReal[p], outImag: &wImag[p], setup: fftSetup, log2n: log2n)
        }

        return out
    }

    private static func forwardRealFFT(
        input: [Float],
        outReal: inout [Float],
        outImag: inout [Float],
        setup: FFTSetup,
        log2n: vDSP_Length
    ) {
        let half = input.count / 2
        outReal.withUnsafeMutableBufferPointer { rPtr in
            outImag.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                input.withUnsafeBytes { raw in
                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                // vDSP real FFT scales forward output by 2.0; scale by 0.5 to obtain true DFT.
                var scale: Float = 0.5
                vDSP_vsmul(split.realp, 1, &scale, split.realp, 1, vDSP_Length(half))
                vDSP_vsmul(split.imagp, 1, &scale, split.imagp, 1, vDSP_Length(half))
            }
        }
    }

    private static func inverseRealFFT(
        inReal: inout [Float],
        inImag: inout [Float],
        output: inout [Float],
        setup: FFTSetup,
        log2n: vDSP_Length
    ) {
        let n = output.count
        let half = n / 2
        inReal.withUnsafeMutableBufferPointer { rPtr in
            inImag.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                output.withUnsafeMutableBytes { raw in
                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ztoc(&split, 1, complexPtr.baseAddress!, 2, vDSP_Length(half))
                }
                var scale = 1.0 / Float(n)
                vDSP_vsmul(output, 1, &scale, &output, 1, vDSP_Length(n))
            }
        }
    }
}
