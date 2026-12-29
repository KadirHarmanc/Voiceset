import CoreAudio
import Foundation

/// Exercises the render kernel with synthetic PCM. Never creates a tap or starts I/O.
@main
enum AppGainTest {
    static func main() {
        let source: [Float] = [1, -1, 0.5, -0.25, 1, -1, 1, -1]
        func run(_ kernel: AppGain.Kernel, samples: [Float] = source,
                 channels: UInt32 = 2, bytes: UInt32 = 32) -> [Float] {
            var output = [Float](repeating: 0, count: samples.count)
            samples.withUnsafeBytes { input in
                output.withUnsafeMutableBytes { result in
                    var src = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: channels, mDataByteSize: UInt32(input.count),
                        mData: UnsafeMutableRawPointer(mutating: input.baseAddress)))
                    var dst = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: 2, mDataByteSize: bytes, mData: result.baseAddress))
                    kernel.render(&src, &dst)
                }
            }
            return output
        }

        let mixer = AppGain.Kernel(50)
        precondition(run(mixer) == source.map { $0 * 0.5 })
        precondition(!mixer.failed.load(ordering: .relaxed))
        precondition(mixer.lastCycle.load(ordering: .relaxed) > 0)
        mixer.set(-40)
        precondition(run(mixer) == [0.375, -0.375, 0.125, -0.0625, 0.125, -0.125, 0, 0])
        let silence = [Float](repeating: 0, count: source.count)
        precondition(run(mixer) == silence)
        mixer.set(150)
        precondition(run(mixer) == [0.25, -0.25, 0.25, -0.125, 0.75, -0.75, 1, -1])
        precondition(run(mixer) == source)
        precondition(run(mixer, samples: silence) == silence)
        precondition(!mixer.failed.load(ordering: .relaxed))
        for (channels, bytes): (UInt32, UInt32) in [(1, 32), (2, 16), (2, 0)] {
            let malformed = AppGain.Kernel(100)
            precondition(run(malformed, channels: channels, bytes: bytes) == silence)
            precondition(malformed.failed.load(ordering: .relaxed))
            precondition(malformed.lastCycle.load(ordering: .relaxed) == 0)
        }

        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        precondition(AppGain.stereo(format, rate: 48_000))
        precondition(!AppGain.stereo(format, rate: 44_100))
        format.mFormatFlags |= kAudioFormatFlagIsNonInterleaved
        precondition(!AppGain.stereo(format, rate: 48_000))
        format.mFormatFlags = kAudioFormatFlagIsSignedInteger
        precondition(!AppGain.stereo(format, rate: 48_000))
        print("AppGain: stereo scaling, ramp, limits, silence and invalid buffers passed")
    }
}
