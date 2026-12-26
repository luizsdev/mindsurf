import AppKit
import ImageIO

extension CapturedFrame {
    /// Holo answers {"x":…,"y":…} on a 0...1000 grid.
    func holoPoint(_ reply: String) -> CGPoint? {
        struct Place: Decodable { let x: Int; let y: Int }
        guard let p = try? JSONDecoder().decode(Place.self, from: Data(reply.utf8)), (0...1000).contains(p.x), (0...1000).contains(p.y),
              encodedSize.width > 0, encodedSize.height > 0 else { return nil }
        return toLogicalPoint(modelX: Double(p.x), modelY: Double(p.y), space: .normalized1000)
    }

    /// Skyfall encodes [row, column] on a 0...1000 grid.
    public func skyfallPoint(_ reply: String) -> CGPoint? {
        struct Prediction: Decodable { let point: [Int] }
        var body = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```json"), body.hasSuffix("```"), body.count >= 9 {
            body = String(body.dropFirst(7).dropLast(3))
        }
        let decoder = JSONDecoder()
        let data = Data(body.utf8)
        let coordinates: [Int]
        if let predictions = try? decoder.decode([Prediction].self, from: data), predictions.count == 1 {
            coordinates = predictions[0].point
        } else if let pair = try? decoder.decode([Int].self, from: data) {
            coordinates = pair
        } else { return nil }
        guard coordinates.count == 2, coordinates.allSatisfy({ (0..<1000).contains($0) }),
              encodedSize.width > 0, encodedSize.height > 0 else { return nil }
        return toLogicalPoint(modelX: Double(coordinates[1]), modelY: Double(coordinates[0]), space: .normalized1000)
    }

    /// The same picture limited to `rect` (global points). A small model is far better on one window than on a whole display.
    func cropped(to rect: CGRect) -> CapturedFrame? {
        let part = rect.intersection(logicalBounds)
        guard !part.isNull, part.width >= 200, part.height >= 140 else { return nil }
        if part == logicalBounds { return self }
        guard let source = CGImageSourceCreateWithData(jpegData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let sx = CGFloat(image.width) / logicalBounds.width, sy = CGFloat(image.height) / logicalBounds.height
        let pixels = CGRect(x: (part.minX - logicalBounds.minX) * sx, y: (part.minY - logicalBounds.minY) * sy,
                            width: part.width * sx, height: part.height * sy).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let cut = image.cropping(to: pixels),
              let jpeg = NSBitmapImageRep(cgImage: cut).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { return nil }
        let bounds = CGRect(x: logicalBounds.minX + pixels.minX / sx, y: logicalBounds.minY + pixels.minY / sy,
                            width: pixels.width / sx, height: pixels.height / sy)
        return CapturedFrame(jpegData: jpeg, logicalBounds: bounds, encodedSize: CGSize(width: cut.width, height: cut.height),
                             dHash: dHash, captureMs: 0, isWindowCrop: true, redactedCount: redactedCount, cursorInImage: nil)
    }

    /// A global point in the planner's coordinates. Unlike `toImagePoint` it also accepts points outside this picture.
    func modelPoint(for point: CGPoint, space: ModelCoordinateSpace) -> CGPoint {
        let (sx, sy) = scaleFactors()
        guard sx > 0, sy > 0 else { return point }
        return toModelPoint(imagePoint: CGPoint(x: (point.x - logicalBounds.minX) / sx, y: (point.y - logicalBounds.minY) / sy), space: space)
    }
}
