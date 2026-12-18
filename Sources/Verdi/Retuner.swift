import AVFoundation
import AudioToolbox
import CoreAudio

/// Retunes everything the Mac plays from A = 440 Hz to A = 432 Hz, live.
///
/// How it works (macOS 14.4 and later, no driver to install):
/// 1. A Core Audio process tap captures the sound of every app except Verdi itself, and mutes
///    the original while Verdi listens (`mutedWhenTapped`).
/// 2. A private aggregate device joins that tap (as input) to the current output device.
/// 3. In the device's I/O callback, the tapped sound goes through Apple's time-pitch unit, set to
///    -31.77 cents (432/440): the pitch drops, the tempo stays the same.
/// 4. The result is written to the output device.
///
/// When the output changes (headphones, AirPods, a display), Verdi rebuilds on the new one.
final class Retuner {
    /// 1200 × log2(432/440): how far below standard tuning 432 Hz sits.
    static let cents: Float = 1200 * Float(log2(432.0 / 440.0))

    enum Failure: LocalizedError {
        case coreAudio(String, OSStatus)
        case noOutput

        var errorDescription: String? {
            switch self {
            case .coreAudio(let what, let status): return "\(what) failed (\(status))."
            case .noOutput: return "No sound output was found."
            }
        }
    }

    private(set) var running = false
    var scopes: (before: Scope, after: Scope)? { renderer.map { ($0.before, $0.after) } }
    var sampleRate: Double { engine?.manualRenderingFormat.sampleRate ?? 48_000 }
    private(set) var outputName = ""

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var engine: AVAudioEngine?
    private var timePitch: AVAudioUnitTimePitch?
    private var renderer: Renderer?
    private let ioQueue = DispatchQueue(label: "dev.sidali.verdi.io", qos: .userInteractive)

    /// Set by `start(recordingTo:)`: the retuned sound is also written to this file (self-test).
    private var recordURL: URL?

    // MARK: - Start and stop

    func start(recordingTo url: URL? = nil) throws {
        if running { stop() }
        recordURL = url
        do {
            try build()
            running = true
        } catch {
            teardown()
            throw error
        }
    }

    func stop() {
        teardown()
        running = false
    }

    private func build() throws {
        let output = try Self.defaultOutputDevice()
        let outputUID = try Self.string(output, kAudioDevicePropertyDeviceUID)
        outputName = (try? Self.string(output, kAudioObjectPropertyName)) ?? "Output"

        // 1. The tap: every process but this one, muted while Verdi listens.
        let me = Self.ownProcessObject()
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: me == kAudioObjectUnknown ? [] : [me])
        description.uuid = UUID()
        description.name = "Verdi"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        var tap = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateProcessTap(description, &tap), "Creating the tap")
        tapID = tap

        // 2. The aggregate device: the tap as input, the current output as output and clock.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Verdi",
            kAudioAggregateDeviceUIDKey: "dev.sidali.verdi." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg), "Creating the output device")
        aggregateID = agg

        // 3. The pitch shifter, rendered by hand from the I/O callback.
        let sampleRate = Self.nominalSampleRate(agg) ?? 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw Failure.coreAudio("Audio format", -1)
        }
        let renderer = Renderer(capacity: 16_384)
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.realtime, format: format, maximumFrameCount: 4096)
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, list in
            renderer.pull(Int(frameCount), into: UnsafeMutableAudioBufferListPointer(list))
            return noErr
        }
        let pitch = AVAudioUnitTimePitch()
        pitch.pitch = Self.cents
        pitch.overlap = 16
        engine.attach(source)
        engine.attach(pitch)
        engine.connect(source, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        try engine.start()
        renderer.render = engine.manualRenderingBlock
        if let recordURL {
            renderer.recorder = try AVAudioFile(forWriting: recordURL, settings: format.settings,
                                                commonFormat: .pcmFormatFloat32, interleaved: false)
            renderer.recordFormat = format
        }
        self.engine = engine
        self.timePitch = pitch
        self.renderer = renderer

        // 4. The I/O callback on the aggregate device.
        var procID: AudioDeviceIOProcID?
        try Self.check(AudioDeviceCreateIOProcIDWithBlock(&procID, agg, ioQueue) { _, input, _, output, _ in
            renderer.process(input: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)),
                             output: UnsafeMutableAudioBufferListPointer(output))
        }, "Opening the output")
        ioProcID = procID
        try Self.check(AudioDeviceStart(agg, procID), "Starting the output")
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown, let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        renderer?.recorder = nil
        engine?.stop()
        engine = nil
        timePitch = nil
        renderer = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Core Audio helpers

    static func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw Failure.coreAudio(what, status) }
    }

    static func defaultOutputDevice() throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device),
                  "Finding the output")
        if device == kAudioObjectUnknown { throw Failure.noOutput }
        return device
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "Reading the output")
        guard let value else { throw Failure.noOutput }
        return value.takeRetainedValue() as String
    }

    static func nominalSampleRate(_ device: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate > 0 else { return nil }
        return rate
    }

    /// The Core Audio object of this process, so the tap leaves Verdi's own sound out.
    static func ownProcessObject() -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr ? object : AudioObjectID(kAudioObjectUnknown)
    }
}

/// The real-time part. Everything happens on the device's I/O thread, one callback at a time:
/// the tapped frames go into a FIFO, the pitch shifter pulls from it, the result goes out.
/// No allocation and no lock once running.
final class Renderer {
    var render: AVAudioEngineManualRenderingBlock?
    var recorder: AVAudioFile?
    /// What the apps played (before) and what Verdi plays (after), for the meter.
    let before = Scope()
    let after = Scope()
    var recordFormat: AVAudioFormat?

    private let capacity: Int
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var readIndex = 0
    private var count = 0

    private let maxFrames = 4096
    private let outLeft: UnsafeMutablePointer<Float>
    private let outRight: UnsafeMutablePointer<Float>
    private let outList: UnsafeMutableAudioBufferListPointer

    init(capacity: Int) {
        self.capacity = capacity
        left = .allocate(capacity: capacity); left.initialize(repeating: 0, count: capacity)
        right = .allocate(capacity: capacity); right.initialize(repeating: 0, count: capacity)
        outLeft = .allocate(capacity: maxFrames); outLeft.initialize(repeating: 0, count: maxFrames)
        outRight = .allocate(capacity: maxFrames); outRight.initialize(repeating: 0, count: maxFrames)
        outList = AudioBufferList.allocate(maximumBuffers: 2)
    }

    deinit {
        left.deallocate(); right.deallocate()
        outLeft.deallocate(); outRight.deallocate()
        free(outList.unsafeMutablePointer)
    }

    /// One I/O cycle: store what the apps played, render the retuned sound, write it out.
    private var cycles = 0
    static let debug = ProcessInfo.processInfo.environment["VERDI_DEBUG"] != nil || CommandLine.arguments.contains("--debug")

    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer) {
        if Self.debug {
            cycles += 1
            if cycles % 200 == 1 {
                let ins = input.map { b -> String in
                    var peak: Float = 0
                    if let d = b.mData?.assumingMemoryBound(to: Float.self) {
                        for i in 0..<(Int(b.mDataByteSize) / 4) { peak = max(peak, abs(d[i])) }
                    }
                    return "\(b.mNumberChannels)ch/\(b.mDataByteSize)B peak \(peak)"
                }
                let outs = output.map { "\($0.mNumberChannels)ch/\($0.mDataByteSize)B" }
                FileHandle.standardError.write("cycle \(cycles) in \(ins) out \(outs) fifo \(count)\n".data(using: .utf8)!)
            }
        }
        push(input)
        let frames = Self.frameCount(output)
        guard frames > 0, frames <= maxFrames, let render else { Self.silence(output); return }

        outList[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: outLeft)
        outList[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: outRight)
        var error: OSStatus = noErr
        let status = render(AVAudioFrameCount(frames), outList.unsafeMutablePointer, &error)
        guard status == .success else { Self.silence(output); return }

        after.write(outLeft, outRight, frames)

        // Out to every output buffer, interleaved or not, any channel count (stereo repeats L/R).
        for buffer in output {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = Int(max(buffer.mNumberChannels, 1))
            let n = min(frames, Int(buffer.mDataByteSize) / (4 * channels))
            for f in 0..<n {
                for c in 0..<channels {
                    data[f * channels + c] = c % 2 == 0 ? outLeft[f] : outRight[f]
                }
            }
        }
        if let recorder, let recordFormat,
           let pcm = AVAudioPCMBuffer(pcmFormat: recordFormat, bufferListNoCopy: outList.unsafePointer) {
            pcm.frameLength = AVAudioFrameCount(frames)
            try? recorder.write(from: pcm)
        }
    }

    /// Called by the pitch shifter for more input: oldest frames first, silence if short.
    func pull(_ frames: Int, into list: UnsafeMutableAudioBufferListPointer) {
        let l = list.count > 0 ? list[0].mData?.assumingMemoryBound(to: Float.self) : nil
        let r = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : l
        for f in 0..<frames {
            var a: Float = 0, b: Float = 0
            if count > 0 {
                a = left[readIndex]; b = right[readIndex]
                readIndex = (readIndex + 1) % capacity
                count -= 1
            }
            l?[f] = a
            r?[f] = b
        }
    }

    /// The tap is the last input stream(s) of the aggregate (the output device may have a mic first).
    private func push(_ input: UnsafeMutableAudioBufferListPointer) {
        guard input.count > 0 else { return }
        let last = input[input.count - 1]
        if last.mNumberChannels >= 2 {
            // Interleaved stereo.
            guard let data = last.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = Int(last.mNumberChannels)
            let frames = Int(last.mDataByteSize) / (4 * channels)
            for f in 0..<frames { append(data[f * channels], data[f * channels + 1]) }
        } else if input.count >= 2 {
            // Two mono streams: left then right.
            let lb = input[input.count - 2], rb = last
            guard let l = lb.mData?.assumingMemoryBound(to: Float.self),
                  let r = rb.mData?.assumingMemoryBound(to: Float.self) else { return }
            let frames = Int(min(lb.mDataByteSize, rb.mDataByteSize)) / 4
            for f in 0..<frames { append(l[f], r[f]) }
        } else if let data = last.mData?.assumingMemoryBound(to: Float.self) {
            let frames = Int(last.mDataByteSize) / 4
            for f in 0..<frames { append(data[f], data[f]) }
        }
    }

    private func append(_ a: Float, _ b: Float) {
        before.write(a, b)
        if count == capacity {
            // Full (the output stalled): drop the oldest frame rather than drift further behind.
            readIndex = (readIndex + 1) % capacity
            count -= 1
        }
        let w = (readIndex + count) % capacity
        left[w] = a; right[w] = b
        count += 1
    }

    private static func frameCount(_ output: UnsafeMutableAudioBufferListPointer) -> Int {
        guard let first = output.first else { return 0 }
        return Int(first.mDataByteSize) / (4 * Int(max(first.mNumberChannels, 1)))
    }

    private static func silence(_ output: UnsafeMutableAudioBufferListPointer) {
        for buffer in output { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
    }
}

/// The last few thousand samples of a signal, mono. Written by the audio thread, read by the
/// meter on the main thread: a torn read only blurs one frame of the display.
final class Scope {
    static let size = 8192
    private let samples = UnsafeMutablePointer<Float>.allocate(capacity: Scope.size)
    private var index = 0

    init() { samples.initialize(repeating: 0, count: Scope.size) }
    deinit { samples.deallocate() }

    func write(_ l: Float, _ r: Float) {
        samples[index] = (l + r) * 0.5
        index = (index + 1) & (Scope.size - 1)
    }

    func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ frames: Int) {
        for f in 0..<frames { write(l[f], r[f]) }
    }

    /// Oldest first.
    func snapshot(into out: inout [Float]) {
        let start = index
        for i in 0..<Scope.size { out[i] = samples[(start + i) & (Scope.size - 1)] }
    }
}
