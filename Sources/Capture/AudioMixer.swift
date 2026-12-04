import Accelerate
import CoreMedia
import Foundation

/// Mixes microphone PCM and ScreenCaptureKit system audio PCM into a uniform
/// 48 kHz, 2-channel, interleaved Float32 CMSampleBuffer stream, with independent
/// volume sliders and lightweight Voice Isolation (high-pass rumble cut + smooth noise gate).
final class AudioMixer {
    private let queue = DispatchQueue(label: "com.anillevi.loomclone.audiomixer")
    private let micEnabled: Bool
    private let systemEnabled: Bool

    private var isMicMuted: Bool = false
    private var micVolume: Float = 1.0
    private var systemVolume: Float = 0.85
    private var voiceIsolationEnabled: Bool = true

    // High-pass filter state (85 Hz at 48 kHz) per channel for rumble/fan suppression
    private var hpPrevInL: Float = 0
    private var hpPrevOutL: Float = 0
    private var hpPrevInR: Float = 0
    private var hpPrevOutR: Float = 0
    private var gateEnvelope: Float = 1.0

    private var systemRingBuffer: [Float] = []
    private let maxSystemBufferFloats = 48000 * 2 / 4 // ~250ms max latency cap

    private var outputFormatDescription: CMAudioFormatDescription?
    private let onOutput: (CMSampleBuffer) -> Void

    init(
        micEnabled: Bool,
        systemEnabled: Bool,
        micVolume: Float = 1.0,
        systemVolume: Float = 0.85,
        voiceIsolation: Bool = true,
        onOutput: @escaping (CMSampleBuffer) -> Void
    ) {
        self.micEnabled = micEnabled
        self.systemEnabled = systemEnabled
        self.micVolume = micVolume
        self.systemVolume = systemVolume
        self.voiceIsolationEnabled = voiceIsolation
        self.onOutput = onOutput
        self.outputFormatDescription = Self.makeStereoFloat32FormatDescription()
    }

    func setMicMuted(_ muted: Bool) {
        queue.async { [weak self] in
            self?.isMicMuted = muted
        }
    }

    func updateGains(micVolume: Float, systemVolume: Float, voiceIsolation: Bool) {
        queue.async { [weak self] in
            self?.micVolume = max(0, min(2.0, micVolume))
            self?.systemVolume = max(0, min(2.0, systemVolume))
            self?.voiceIsolationEnabled = voiceIsolation
        }
    }

    func reset() {
        queue.async { [weak self] in
            self?.systemRingBuffer.removeAll(keepingCapacity: true)
            self?.hpPrevInL = 0
            self?.hpPrevOutL = 0
            self?.hpPrevInR = 0
            self?.hpPrevOutR = 0
            self?.gateEnvelope = 1.0
        }
    }

    func pushMicSample(_ sampleBuffer: CMSampleBuffer) {
        guard micEnabled else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard pts.isValid, var micFloats = Self.extractStereoFloat32(from: sampleBuffer), !micFloats.isEmpty else {
                return
            }

            if self.voiceIsolationEnabled && !self.isMicMuted {
                self.applyVoiceIsolation(&micFloats)
            }

            let micGain: Float = self.isMicMuted ? 0.0 : self.micVolume
            let sysGain: Float = self.systemVolume
            var outputFloats = [Float](repeating: 0, count: micFloats.count)

            if self.systemEnabled {
                let sysCount = min(micFloats.count, self.systemRingBuffer.count)
                for i in 0..<micFloats.count {
                    let m = micFloats[i] * micGain
                    let s = (i < sysCount ? self.systemRingBuffer[i] : 0.0) * sysGain
                    outputFloats[i] = Self.softClip(m + s)
                }
                if sysCount > 0 {
                    self.systemRingBuffer.removeFirst(sysCount)
                }
            } else {
                for i in 0..<micFloats.count {
                    outputFloats[i] = Self.softClip(micFloats[i] * micGain)
                }
            }

            if let outSB = self.makeSampleBuffer(from: outputFloats, pts: pts) {
                self.onOutput(outSB)
            }
        }
    }

    func pushSystemSample(_ sampleBuffer: CMSampleBuffer) {
        guard systemEnabled else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard pts.isValid, var sysFloats = Self.extractStereoFloat32(from: sampleBuffer), !sysFloats.isEmpty else {
                return
            }

            if self.micEnabled {
                self.systemRingBuffer.append(contentsOf: sysFloats)
                if self.systemRingBuffer.count > self.maxSystemBufferFloats {
                    let overflow = self.systemRingBuffer.count - self.maxSystemBufferFloats
                    let drop = (overflow / 2) * 2
                    if drop > 0 {
                        self.systemRingBuffer.removeFirst(drop)
                    }
                }
            } else {
                let sysGain = self.systemVolume
                for i in 0..<sysFloats.count {
                    sysFloats[i] = Self.softClip(sysFloats[i] * sysGain)
                }
                if let outSB = self.makeSampleBuffer(from: sysFloats, pts: pts) {
                    self.onOutput(outSB)
                }
            }
        }
    }

    /// 1st-order 85 Hz high-pass filter + smooth downward expander to reduce fan/room noise.
    private func applyVoiceIsolation(_ samples: inout [Float]) {
        let alpha: Float = 0.989 // ~85 Hz cutoff at 48 kHz
        let frameCount = samples.count / 2
        guard frameCount > 0 else { return }

        var sumSq: Float = 0
        for f in 0..<frameCount {
            let idx = f * 2
            let inL = samples[idx]
            let outL = alpha * (hpPrevOutL + inL - hpPrevInL)
            hpPrevInL = inL
            hpPrevOutL = outL

            let inR = samples[idx + 1]
            let outR = alpha * (hpPrevOutR + inR - hpPrevInR)
            hpPrevInR = inR
            hpPrevOutR = outR

            samples[idx] = outL
            samples[idx + 1] = outR
            sumSq += outL * outL + outR * outR
        }

        let rms = sqrt(sumSq / Float(samples.count))
        let threshold: Float = 0.008 // ~-42 dBFS noise floor
        let targetGain: Float = rms >= threshold ? 1.0 : max(0.08, (rms / threshold) * (rms / threshold))

        // Smooth envelope across buffer so speech attacks are crisp and release is natural
        let coeff: Float = targetGain > gateEnvelope ? 0.35 : 0.08
        for f in 0..<frameCount {
            gateEnvelope += (targetGain - gateEnvelope) * coeff
            let idx = f * 2
            samples[idx] *= gateEnvelope
            samples[idx + 1] *= gateEnvelope
        }
    }

    private static func softClip(_ x: Float) -> Float {
        if x > 0.85 || x < -0.85 {
            return tanhf(x)
        }
        return x
    }

    private static func makeStereoFloat32FormatDescription() -> CMAudioFormatDescription? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var desc: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &desc
        )
        return status == noErr ? desc : nil
    }

    private func makeSampleBuffer(from floats: [Float], pts: CMTime) -> CMSampleBuffer? {
        guard let formatDesc = outputFormatDescription else { return nil }
        let frameCount = floats.count / 2
        guard frameCount > 0 else { return nil }

        let byteCount = floats.count * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }

        let copyStatus = floats.withUnsafeBytes { rawPtr -> OSStatus in
            guard let base = rawPtr.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        return sbStatus == noErr ? sampleBuffer : nil
    }

    private static func extractStereoFloat32(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }

        let asbd = asbdPtr.pointee
        let numFrames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numFrames > 0, asbd.mFormatID == kAudioFormatLinearPCM else { return nil }

        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = Int(asbd.mChannelsPerFrame)
        guard isFloat, asbd.mBitsPerChannel == 32, channels >= 1 else { return nil }

        var neededSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &neededSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard neededSize > 0 else { return nil }

        let rawABL = UnsafeMutableRawPointer.allocate(
            byteCount: neededSize,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawABL.deallocate() }
        let ablPtr = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

        var retainedBlock: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: neededSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &retainedBlock
        )
        guard status == noErr else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        var stereo = [Float](repeating: 0, count: numFrames * 2)

        if isNonInterleaved {
            guard buffers.count >= 1, let ch0Raw = buffers[0].mData else { return nil }
            let ch0 = ch0Raw.assumingMemoryBound(to: Float.self)
            let ch0Count = min(numFrames, Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size)

            if buffers.count >= 2, let ch1Raw = buffers[1].mData {
                let ch1 = ch1Raw.assumingMemoryBound(to: Float.self)
                let ch1Count = min(numFrames, Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.size)
                let frames = min(ch0Count, ch1Count)
                for f in 0..<frames {
                    stereo[f * 2] = ch0[f]
                    stereo[f * 2 + 1] = ch1[f]
                }
            } else {
                for f in 0..<ch0Count {
                    let s = ch0[f]
                    stereo[f * 2] = s
                    stereo[f * 2 + 1] = s
                }
            }
        } else {
            guard buffers.count >= 1, let dataRaw = buffers[0].mData else { return nil }
            let src = dataRaw.assumingMemoryBound(to: Float.self)
            let availableFrames = min(numFrames, Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.size * channels))
            if channels == 2 {
                stereo.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress?.update(from: src, count: availableFrames * 2)
                }
            } else if channels == 1 {
                for f in 0..<availableFrames {
                    let s = src[f]
                    stereo[f * 2] = s
                    stereo[f * 2 + 1] = s
                }
            } else {
                for f in 0..<availableFrames {
                    stereo[f * 2] = src[f * channels]
                    stereo[f * 2 + 1] = src[f * channels + 1]
                }
            }
        }

        return stereo
    }
}
