import AudioToolbox
import CoreAudio
import Foundation

/// Address only the current default output. A second mute hotkey would undo the first one.
enum LiveOutput {
    struct Device: Equatable, Sendable {
        let id: AudioDeviceID
        let level: Float?
        let muted: Bool?
    }

    enum Change: Equatable, Sendable {
        case level(Float), mute(Bool), already, unavailable
    }

    static func change(_ action: LiveMedia.Sound, on device: Device) -> Change {
        switch action {
        case .up, .down:
            guard let level = device.level, (0...1).contains(level) else { return .unavailable }
            let target = min(1, max(0, level + (action == .up ? 0.125 : -0.125)))
            return level == target ? .already : .level(target)
        case .mute, .unmute:
            guard let muted = device.muted else { return .unavailable }
            return muted == (action == .mute) ? .already : .mute(!muted)
        }
    }

    private static func read<T: FixedWidthInteger>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                  scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let code = withUnsafeMutableBytes(of: &value) { bytes in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, bytes.baseAddress!)
        }
        return code == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    static func current() -> Device? {
        guard let id: AudioDeviceID = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                            scope: kAudioObjectPropertyScopeGlobal), id != kAudioObjectUnknown else { return nil }
        let bits: UInt32? = read(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let muted: UInt32? = read(id, kAudioDevicePropertyMute)
        return Device(id: id, level: bits.map(Float.init(bitPattern:)), muted: muted.map { $0 != 0 })
    }

    static func set(_ change: Change, on device: Device) -> Bool {
        let selector: AudioObjectPropertySelector
        var value: UInt32
        switch change {
        case .level(let level):
            guard (0...1).contains(level) else { return false }
            selector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
            value = level.bitPattern
        case .mute(let mute):
            selector = kAudioDevicePropertyMute
            value = mute ? 1 : 0
        case .already, .unavailable: return false
        }
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var writable = DarwinBoolean(false)
        guard current() == device, AudioObjectIsPropertySettable(device.id, &address, &writable) == noErr,
              writable.boolValue else { return false }
        return AudioObjectSetPropertyData(device.id, &address, 0, nil, 4, &value) == noErr
    }

    static func verified(_ change: Change, from before: Device, to after: Device?) -> Bool {
        guard let output = after else { return false }
        guard output.id != kAudioObjectUnknown, output.id == before.id else { return false }
        switch change {
        case .level(let level):
            guard let actual = output.level, let prior = before.level,
                  actual.isFinite, prior.isFinite, level != prior else { return false }
            return abs(actual - level) < 0.035 && (level > prior ? actual > prior : actual < prior)
        case .mute(let muted): return output.muted == muted
        case .already, .unavailable: return false
        }
    }
}
