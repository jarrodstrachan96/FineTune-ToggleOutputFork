// FineTune/Audio/InputEQ/InputEQController.swift
import AudioToolbox
import Foundation
import os

/// Runs one microphone through the 10-band EQ into FinerTune Mic.
///
/// A private aggregate device joins the real microphone (clock source) with the
/// hidden FinerTune Mic Feed output (drift-compensated to the mic's clock), so a
/// single IO proc reads the mic, equalizes it, and writes it to the feed in the
/// same cycle. Apps recording from FinerTune Mic hear the result.
///
/// `start`, `stop` and `updateSettings` are called on the main thread; the IO
/// proc runs on Core Audio's real-time thread and only touches preallocated state.
nonisolated final class InputEQController: @unchecked Sendable {
    enum ControllerError: LocalizedError {
        case deviceMissing(String)
        case coreAudio(String, OSStatus)

        var errorDescription: String? {
            switch self {
            case .deviceMissing(let what): "\(what) isn't available."
            case .coreAudio(let step, let status): "\(step) failed (\(status))."
            }
        }
    }

    let sourceUID: String
    private(set) var sampleRate: Double = 48000

    private let logger = Logger(subsystem: "com.finetuneapp.FinerTune", category: "InputEQController")
    private let queue = DispatchQueue(label: "InputEQController", qos: .userInteractive)

    private var aggregateID: AudioObjectID = .unknown
    private var procID: AudioDeviceIOProcID?
    private var eq: EQProcessor?

    // RT state, written before AudioDeviceStart and read-only afterwards.
    private nonisolated(unsafe) var feedBufferIndex = 0
    private nonisolated(unsafe) var rtEQ: EQProcessor?
    private let scratch: UnsafeMutablePointer<Float>
    private static let scratchFrames = 16384

    init(sourceUID: String) {
        self.sourceUID = sourceUID
        scratch = .allocate(capacity: Self.scratchFrames * 2)
        scratch.initialize(repeating: 0, count: Self.scratchFrames * 2)
    }

    deinit {
        stop()
        scratch.deallocate()
    }

    var isRunning: Bool { procID != nil }

    // MARK: - Lifecycle (main thread)

    func start(settings: EQSettings) throws {
        guard !isRunning else { return }
        guard let sourceID = FinerTuneMicDriver.deviceID(forUID: sourceUID) else {
            throw ControllerError.deviceMissing("The microphone")
        }
        guard let feedID = FinerTuneMicDriver.feedDeviceID() else {
            throw ControllerError.deviceMissing("FinerTune Mic")
        }

        // Run FinerTune Mic at the microphone's rate so the aggregate needs no conversion.
        sampleRate = (try? sourceID.readNominalSampleRate()) ?? 48000
        if let feedRate = try? feedID.readNominalSampleRate(), feedRate != sampleRate {
            var rate = sampleRate
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectSetPropertyData(feedID, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &rate)
            if status != noErr {
                logger.warning("Couldn't set FinerTune Mic to \(self.sampleRate) Hz (\(status)); the aggregate will resample")
            }
        }

        // Output buffers arrive in sub-device order: the mic's own outputs (a headset's
        // speaker, say) come first, then the feed's single stream.
        let sourceOutputStreams = sourceID.streamCount(scope: kAudioObjectPropertyScopeOutput)
        feedBufferIndex = sourceOutputStreams

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "FinerTune-InputEQ",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: sourceUID,
            kAudioAggregateDeviceClockDeviceKey: sourceUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: sourceUID, kAudioSubDeviceDriftCompensationKey: false],
                [kAudioSubDeviceUIDKey: FinerTuneMicDriver.feedUID, kAudioSubDeviceDriftCompensationKey: true],
            ],
        ]

        var newAggregate: AudioObjectID = .unknown
        var status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate)
        guard status == noErr else { throw ControllerError.coreAudio("Creating the audio route", status) }
        aggregateID = newAggregate
        CrashGuard.trackDevice(newAggregate)

        guard newAggregate.waitUntilReady(timeout: 2.0) else {
            teardown()
            throw ControllerError.coreAudio("Preparing the audio route", -1)
        }
        if let aggregateRate = try? newAggregate.readNominalSampleRate() { sampleRate = aggregateRate }

        let processor = EQProcessor(sampleRate: sampleRate)
        processor.updateSettings(settings)
        eq = processor
        rtEQ = processor

        status = AudioDeviceCreateIOProcIDWithBlock(&procID, newAggregate, queue) {
            @Sendable [weak self] _, inputData, _, outputData, _ in
            guard let self else {
                Self.silence(outputData)
                return
            }
            self.process(input: inputData, output: outputData)
        }
        guard status == noErr else {
            teardown()
            throw ControllerError.coreAudio("Creating the audio callback", status)
        }

        if sourceOutputStreams > 0 {
            setOutputStreamUsage(aggregateID: newAggregate, onlyStreamAt: sourceOutputStreams,
                                 streamCount: sourceOutputStreams + 1)
        }

        status = AudioDeviceStart(newAggregate, procID)
        guard status == noErr else {
            teardown()
            throw ControllerError.coreAudio("Starting the microphone", status)
        }
        logger.info("Input EQ running: \(self.sourceUID, privacy: .public) → FinerTune Mic at \(self.sampleRate) Hz")
    }

    func stop() {
        guard aggregateID != .unknown else { return }
        teardown()
        logger.info("Input EQ stopped")
    }

    func updateSettings(_ settings: EQSettings) {
        eq?.updateSettings(settings)
    }

    private func teardown() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != .unknown {
            CrashGuard.untrackDevice(aggregateID)
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        aggregateID = .unknown
        rtEQ = nil
        eq = nil
    }

    /// Turns off every output stream except the feed, so the IO proc never drives a
    /// headset's speaker (which would otherwise get our zeroed buffers mixed in).
    private func setOutputStreamUsage(aggregateID: AudioObjectID, onlyStreamAt index: Int, streamCount: Int) {
        guard let procID else { return }
        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let totalSize = headerSize + streamCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: totalSize, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment
        )
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(streamCount), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        for stream in 0..<streamCount {
            raw.storeBytes(
                of: UInt32(stream == index ? 1 : 0),
                toByteOffset: headerSize + stream * MemoryLayout<UInt32>.size,
                as: UInt32.self
            )
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, UInt32(totalSize), raw)
        if status != noErr {
            logger.warning("Couldn't limit output streams (\(status)); the mic's own output gets silence")
        }
    }

    // MARK: - Real-time processing

    private static func silence(_ outputData: UnsafeMutablePointer<AudioBufferList>) {
        for buffer in UnsafeMutableAudioBufferListPointer(outputData) {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
    }

    /// Mic → stereo → EQ → limiter → FinerTune Mic Feed. No allocation, locks or logging.
    private func process(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        let feedIndex = feedBufferIndex
        for (index, buffer) in outputs.enumerated() where index != feedIndex {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard feedIndex < outputs.count, let feedData = outputs[feedIndex].mData else { return }
        let feed = feedData.assumingMemoryBound(to: Float.self)
        let feedChannels = max(Int(outputs[feedIndex].mNumberChannels), 1)
        let feedFrames = Int(outputs[feedIndex].mDataByteSize) / (MemoryLayout<Float>.size * feedChannels)

        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let eq = rtEQ, inputs.count > 0, let micData = inputs[0].mData else {
            memset(feedData, 0, Int(outputs[feedIndex].mDataByteSize))
            return
        }
        let mic = micData.assumingMemoryBound(to: Float.self)
        let micChannels = max(Int(inputs[0].mNumberChannels), 1)
        let micFrames = Int(inputs[0].mDataByteSize) / (MemoryLayout<Float>.size * micChannels)
        let frames = min(feedFrames, micFrames, Self.scratchFrames)

        // First channel → left; second channel (if any) → right, else duplicate the first.
        let rightOffset = micChannels > 1 ? 1 : 0
        for frame in 0..<frames {
            scratch[frame * 2] = mic[frame * micChannels]
            scratch[frame * 2 + 1] = mic[frame * micChannels + rightOffset]
        }

        eq.process(input: scratch, output: scratch, frameCount: frames)
        SoftLimiter.processBuffer(scratch, sampleCount: frames * 2)

        if feedChannels == 2 {
            memcpy(feed, scratch, frames * 2 * MemoryLayout<Float>.size)
        } else {
            for frame in 0..<frames {
                for channel in 0..<feedChannels {
                    feed[frame * feedChannels + channel] = scratch[frame * 2 + min(channel, 1)]
                }
            }
        }
        if frames < feedFrames {
            memset(feed + frames * feedChannels, 0, (feedFrames - frames) * feedChannels * MemoryLayout<Float>.size)
        }
    }
}
