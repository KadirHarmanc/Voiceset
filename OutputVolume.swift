import Foundation
import CoreAudio
import AudioToolbox

/// Hardware output only. Reading a snapshot never changes a device or its mute state.
final class OutputVolume {
    private typealias Address = AudioObjectPropertyAddress
    private typealias Control = (address: Address, value: Float, writable: Bool)

    init() {}

    private func address(_ selector: AudioObjectPropertySelector,
                         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                         scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> Address {
        Address(mSelector: selector, mScope: scope, mElement: element)
    }

    private func read<T>(_ id: AudioObjectID, _ address: Address, _ initial: T) -> T? {
        var a = address
        guard AudioObjectHasProperty(id, &a) else { return nil }
        var value = initial
        var bytes = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &a, 0, nil, &bytes, $0.baseAddress!)
        }
        guard result == noErr, bytes == MemoryLayout<T>.size else { return nil }
        return value
    }

    private func device() -> AudioDeviceID? {
        let a = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        guard let id = read(AudioObjectID(kAudioObjectSystemObject), a, AudioDeviceID(0)),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private func name(_ id: AudioDeviceID) -> String {
        let a = address(kAudioObjectPropertyName, scope: kAudioObjectPropertyScopeGlobal)
        let value = read(id, a, Optional<Unmanaged<CFString>>.none) ?? nil
        return value.map { $0.takeRetainedValue() as String } ?? "Ses çıkışı"
    }

    private func isWritable(_ id: AudioDeviceID, _ address: Address) -> Bool {
        var a = address
        var writable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &a, &writable) == noErr && writable.boolValue
    }

    // Some devices only expose controls for their individual output channels.
    private func channels(_ id: AudioDeviceID) -> [UInt32] {
        var a = address(kAudioDevicePropertyStreamConfiguration)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size else { return [] }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                     alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, buffer) == noErr else { return [] }
        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        let count = list.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard (1...256).contains(count) else { return [] }
        return Array(1...UInt32(count))
    }

    private func controls(_ id: AudioDeviceID, mute: Bool) -> [Control] {
        let selector = mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar
        func control(_ a: Address) -> Control? {
            let value: Float
            if mute {
                guard let n = read(id, a, UInt32(0)) else { return nil }
                value = n == 0 ? 0 : 1
            } else {
                guard let n = read(id, a, Float32(0)), n.isFinite else { return nil }
                value = min(1, max(0, n))
            }
            return (a, value, isWritable(id, a))
        }
        // Prefer the physical main control. A virtual main preserves the device's
        // channel balance when the hardware doesn't expose a shared slider.
        if let main = control(address(selector)) { return [main] }
        if !mute, let main = control(address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)),
           main.writable { return [main] }
        let ids = channels(id)
        let found = ids.compactMap { control(address(selector, $0)) }
        guard found.count == ids.count else { return [] }
        return found
    }

    private func adjustable(_ list: [Control]) -> Bool {
        !list.isEmpty && list.allSatisfy { $0.writable }
    }

    func snapshot() -> (name: String, volume: Int, muted: Bool, canSetVolume: Bool, canMute: Bool) {
        guard let id = device() else { return ("Ses çıkışı yok", 0, false, false, false) }
        let levels = controls(id, mute: false)
        let mutes = controls(id, mute: true)
        let peak = levels.map { $0.value }.max() ?? 0
        let muted = !mutes.isEmpty && mutes.allSatisfy { $0.value != 0 }
        return (name(id), Int((peak * 100).rounded()), muted, adjustable(levels), adjustable(mutes))
    }

    func setVolume(_ percent: Int) {
        guard let id = device() else { return }
        let levels = controls(id, mute: false)
        guard adjustable(levels), let peak = levels.map({ $0.value }).max(), device() == id else { return }
        let target = Float32(min(100, max(0, percent))) / 100
        for control in levels {
            var a = control.address
            var value = peak > 0 ? target * (control.value / peak) : target
            guard AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
                else { return }
        }
    }

    func setMuted(_ mute: Bool) {
        guard let id = device() else { return }
        let mutes = controls(id, mute: true)
        guard adjustable(mutes), device() == id else { return }
        for control in mutes {
            var a = control.address
            var value: UInt32 = mute ? 1 : 0
            guard AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
                else { return }
        }
    }
}
