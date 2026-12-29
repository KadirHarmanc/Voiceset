import CoreAudio
import Foundation
import Synchronization

/// One private, device-specific path per opted-in app. The caller serializes
/// setup, changes and teardown off the main thread, and polls valid while in use.
final class AppGain {
    enum Failure: Error {
        case unsupported, unavailable, noAudio, hal(OSStatus)
    }

    // The I/O block owns only the kernel. No queues, locks, allocation, file
    // access or HAL property queries on the real-time thread.
    final class Kernel: @unchecked Sendable {
        private let target: Atomic<Int>
        private var previous: Float  // only touched by the HAL after startup
        let failed = Atomic<Bool>(false)
        let lastCycle = Atomic<UInt64>(0)

        init(_ percent: Int) {
            let value = min(100, max(0, percent))
            previous = Float(value) / 100
            target = Atomic(value)
        }

        func set(_ percent: Int) {
            target.store(min(100, max(0, percent)), ordering: .relaxed)
        }

        func render(_ input: UnsafePointer<AudioBufferList>,
                    _ output: UnsafeMutablePointer<AudioBufferList>) {
            guard input.pointee.mNumberBuffers == 1, output.pointee.mNumberBuffers == 1 else {
                failed.store(true, ordering: .relaxed)
                return
            }
            let src = input.pointee.mBuffers, dst = output.pointee.mBuffers
            guard src.mNumberChannels == 2, dst.mNumberChannels == 2,
                  src.mDataByteSize == dst.mDataByteSize, src.mDataByteSize > 0,
                  src.mDataByteSize % 8 == 0, let from = src.mData, let to = dst.mData else {
                failed.store(true, ordering: .relaxed)
                return
            }
            let samples = from.assumingMemoryBound(to: Float.self)
            let result = to.assumingMemoryBound(to: Float.self)
            let end = Float(target.load(ordering: .relaxed)) / 100
            let frames = Int(src.mDataByteSize / 8)
            // Smooth each change over one buffer, preserving stereo balance.
            let step = (end - previous) / Float(frames)
            for frame in 0..<frames {
                let gain = frame + 1 == frames ? end : previous + step * Float(frame + 1)
                let i = frame * 2
                result[i] = samples[i] * gain
                result[i+1] = samples[i+1] * gain
            }
            previous = end
            lastCycle.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), ordering: .relaxed)
        }
    }

    private let system = AudioHardwareSystem.shared
    private let kernel: Kernel
    private let device: AudioHardwareDevice
    private let rate: Double
    private let clients: [pid_t: AudioObjectID]
    private var tap: AudioHardwareTap?
    private var aggregate: AudioHardwareAggregateDevice?
    private var io: AudioDeviceIOProcID?

    init(pids: [pid_t], percent: Int) throws {
        guard !pids.isEmpty, pids.allSatisfy({ $0 > 0 && $0 != getpid() }),
              let output = try system.defaultOutputDevice, try output.isAlive else {
            throw Failure.unavailable
        }
        device = output
        rate = try output.nominalSampleRate
        kernel = Kernel(percent)
        clients = try Self.processes(pids, on: output.id)

        let physical: [UInt32] = [
            kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
            kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeThunderbolt,
            kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
            kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort
        ]
        let outputs = try output.streams.filter { try $0.direction == .output }
        guard physical.contains(try output.transportType), outputs.count == 1,
              Self.stereo(try outputs[0].virtualFormat, rate: rate) else { throw Failure.unsupported }
        do {
            try start()
        } catch {
            stop()
            throw error
        }
    }

    /// Use the output scope explicitly: meeting apps can use a separate mic.
    private static func processes(_ pids: [pid_t], on device: AudioObjectID) throws -> [pid_t: AudioObjectID] {
        let address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyDevices,
                                                mScope: kAudioObjectPropertyScopeOutput,
                                                mElement: kAudioObjectPropertyElementMain)
        var ids: [pid_t: AudioObjectID] = [:]
        for pid in Set(pids) {
            guard let process = try AudioHardwareSystem.shared.process(for: pid),
                  try process.pid == pid, try process.isRunningOutput else { throw Failure.unavailable }
            let data = try process.propertyData(address: address)
            guard data.count == MemoryLayout<AudioObjectID>.size,
                  data.withUnsafeBytes({ $0.loadUnaligned(as: AudioObjectID.self) }) == device
            else { throw Failure.unsupported }
            ids[pid] = process.id
        }
        return ids
    }

    static func stereo(_ format: AudioStreamBasicDescription, rate: Double) -> Bool {
        let mask = kAudioFormatFlagIsFloat | kAudioFormatFlagIsBigEndian | kAudioFormatFlagIsNonInterleaved
        return rate.isFinite && rate > 0 && format.mSampleRate == rate &&
            format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & mask == kAudioFormatFlagIsFloat &&
            format.mChannelsPerFrame == 2 && format.mBitsPerChannel == 32 && format.mBytesPerFrame == 8
    }

    private func start() throws {
        let uid = try device.uid
        let description = CATapDescription(processes: Array(clients.values), deviceUID: uid, stream: 0)
        description.name = "Uygulama sesi"
        description.isPrivate = true
        description.isProcessRestoreEnabled = false
        description.muteBehavior = .mutedWhenTapped
        guard let tap = try system.makeProcessTap(description: description) else { throw Failure.unavailable }
        self.tap = tap
        guard Self.stereo(try tap.format, rate: rate) else { throw Failure.unsupported }

        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid,
                                                     kAudioSubDeviceInputChannelsKey: 0] as [String: Any]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: try tap.uid,
                                              kAudioSubTapDriftCompensationKey: true] as [String: Any]]
        ]
        guard let aggregate = try system.makeAggregateDevice(description: config) else { throw Failure.unavailable }
        self.aggregate = aggregate
        // Some drivers expose input streams despite the output-only request.
        // Never start if the tap isn't the only input or formats don't match.
        for _ in 0..<20 {
            if (try? routeReady(aggregate)) == true { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard try routeReady(aggregate), try sourcesValid() else { throw Failure.unsupported }
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate.id, nil) { [kernel] _, input, _, output, _ in
            kernel.render(input, output)
        }
        guard status == noErr, let proc else { throw Failure.hal(status) }
        io = proc
        let result = AudioDeviceStart(aggregate.id, proc)
        guard result == noErr else { throw Failure.hal(result) }

        // A denied tap can supply zero-filled buffers. Reassert the same
        // selection so a permission error from HAL also tears down the route.
        try tap.setDescription(description)

        // Accept silent content, but fail open if HAL never supplies a buffer.
        for _ in 0..<50 {
            if kernel.failed.load(ordering: .relaxed) { break }
            if kernel.lastCycle.load(ordering: .relaxed) != 0, valid { return }
            Thread.sleep(forTimeInterval: 0.01)
        }
        throw Failure.noAudio
    }

    private func routeReady(_ aggregate: AudioHardwareAggregateDevice) throws -> Bool {
        let streams = try aggregate.streams
        guard streams.count == 2, try streams.filter({ try $0.direction == .input }).count == 1,
              try aggregate.activeSubtaps.count == 1,
              try aggregate.inputStreamConfiguration.map(\.mNumberChannels) == [2],
              try aggregate.outputStreamConfiguration.map(\.mNumberChannels) == [2] else { return false }
        return try streams.allSatisfy { Self.stereo(try $0.virtualFormat, rate: rate) }
    }

    private func sourcesValid() throws -> Bool {
        guard try system.defaultOutputDevice?.id == device.id, try device.isAlive,
              try device.nominalSampleRate == rate else { return false }
        return try Self.processes(Array(clients.keys), on: device.id) == clients
    }

    var valid: Bool {
        guard let aggregate, io != nil, !kernel.failed.load(ordering: .relaxed) else { return false }
        let last = kernel.lastCycle.load(ordering: .relaxed)
        guard last > 0, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- last < 1_000_000_000,
              (try? sourcesValid()) == true, (try? routeReady(aggregate)) == true else { return false }
        return true
    }

    func set(_ percent: Int) { kernel.set(percent) }

    func stop() {
        if let aggregate {
            if let io {
                AudioDeviceStop(aggregate.id, io)
                AudioDeviceDestroyIOProcID(aggregate.id, io)
                self.io = nil
            }
            try? system.destroyAggregateDevice(aggregate)
            self.aggregate = nil
        }
        if let tap {
            try? system.destroyProcessTap(tap)
            self.tap = nil
        }
    }

    deinit { stop() }
}
