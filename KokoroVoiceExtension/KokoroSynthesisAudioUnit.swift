import Foundation
import AVFoundation
import AudioToolbox
import KokoroVoiceShared
import os
#if canImport(KVRenderCore)
import KVRenderCore
#endif
#if os(macOS)
import AppKit
import CoreAudioKit
#endif

// Both the render closure and worker retain storage independently of the AU.
// No request owns the AU. Cancellation invalidates its generation in C.
private final class RenderStorage: @unchecked Sendable {
    static let sampleRate: UInt32 = 24_000
    static let capacity = sampleRate * 64
    static let scratchFrames: UInt32 = 65_536
    let raw: OpaquePointer
    let scratch: UnsafeMutablePointer<Float>
    let log = Logger(subsystem: "com.kokorovoice.app.extension", category: "Synthesis")

    init() throws {
        guard let core = kv_create(Self.capacity) else { throw KokoroEngineError.invalidAudioFormat }
        raw = core
        scratch = .allocate(capacity: Int(Self.scratchFrames))
        scratch.initialize(repeating: 0, count: Int(Self.scratchFrames))
    }

    deinit {
        scratch.deallocate()
        kv_destroy(raw)
    }

    func report(_ id: UInt64, event: String) {
        var s = KVStats()
        guard kv_stats(raw, id, &s) else { return }
        let summary = "request=\(id) \(event) offline=\(s.offline) flags=\(s.flags) calls=\(s.calls) " +
            "ms=\(s.elapsedNS / 1_000_000) firstPullMs=\(s.firstPullNS / 1_000_000) " +
            "firstAudioMs=\(s.firstSpeechNS / 1_000_000) finalMs=\(s.finalNS / 1_000_000) " +
            "produced=\(s.produced) consumed=\(s.consumed) pauses=\(s.pauses) peak=\(s.peak) " +
            "padding=\(s.padding) longestGap=\(s.longestGap) tail=\(s.tail) waits=\(s.waits) stalls=\(s.stalls) maxWaitMs=\(s.maxWaitNS / 1_000_000) " +
            "finished=\(s.finished) failed=\(s.failed)"
        log.notice("\(summary, privacy: .public)")
    }

    // Never hold a Swift pointer over an await. Only the producer yields on a
    // full ring. A slow host cannot cause an unbounded queue of MLX arrays.
    func submit(_ id: UInt64, audio: [Float]?, start: Int = 0, count: Int, last: Bool) async throws {
        if let audio = audio {
            guard start >= 0, count >= 0, start <= audio.count, count <= audio.count - start else {
                throw KokoroEngineError.invalidAudioFormat
            }
        }
        var offset = 0
        while offset < count {
            try Task.checkCancellation()
            let size = UInt32(min(count - offset, 16384))
            let final = last && offset + Int(size) == count
            let accepted: Int64
            if let audio = audio {
                accepted = audio.withUnsafeBufferPointer { p in
                    kv_write(raw, id, p.baseAddress!.advanced(by: start + offset), size, final)
                }
            } else {
                accepted = kv_write(raw, id, nil, size, false)
            }
            guard accepted >= 0 else { throw CancellationError() }
            if accepted == 0 {
                try await Task.sleep(nanoseconds: 2_000_000)
            } else {
                offset += Int(accepted)
            }
        }
    }

    func produce(_ id: UInt64, resource: URL?, voice: String, ssml: String) async {
        do {
            try Task.checkCancellation()
            log.notice("request=\(id) worker started")
            let segments = SSMLParser.parse(ssml)
            try Task.checkCancellation()
            guard let resource = resource,
                  FileManager.default.isReadableFile(atPath: resource.appendingPathComponent("kokoro-v1_0.safetensors").path)
            else { throw KokoroEngineError.modelNotLoaded }
            log.notice("request=\(id) awaiting engine segments=\(segments.count)")
            try await KokoroEngine.shared.loadModel(from: resource)
            try Task.checkCancellation()
            log.notice("request=\(id) engine ready")
            var partNumber = 0
            for (index, segment) in segments.enumerated() {
                try Task.checkCancellation()
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let pause = segment.pauseBefore
                if pause.isFinite && pause > 0 {
                    let frames = Int(min(pause, 30) * Constants.sampleRate)
                    try await submit(id, audio: nil, count: frames, last: false)
                }
                var pending = Array(ReadingPlan.parts(text, opening: partNumber == 0).reversed())
                while let source = pending.popLast() {
                    try Task.checkCancellation()
                    let part = source.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !part.isEmpty else { continue }
                    let started = DispatchTime.now().uptimeNanoseconds
                    var samples: [Float]
                    do {
                        // Leave margin for short initial inference. The engine still
                        // enforces its absolute 510-token maximum on every retry.
                        let budget = partNumber == 0 ? 180 : 384
                        log.notice("request=\(id) generating part=\(partNumber + 1) chars=\(part.count)")
                        samples = try await KokoroEngine.shared.generateAudio(
                            text: part, voiceId: voice, speed: segment.rate, tokenLimit: budget)
                    } catch KokoroEngineError.tooManyTokens {
                        guard let (left, right) = ReadingPlan.retry(part) else {
                            throw KokoroEngineError.tooManyTokens
                        }
                        log.notice("request=\(id) retry split chars=\(part.count)")
                        pending.append(right)
                        pending.append(left)
                        continue
                    }
                    try Task.checkCancellation()
                    guard !samples.isEmpty else { continue }
                    partNumber += 1
                    let generated = DispatchTime.now().uptimeNanoseconds
                    let last = index == segments.count - 1 && pending.isEmpty
                    // Only shorten measured near-zero runs at the request edges.
                    // SSML breaks and internal phrase timing are left intact.
                    let opening = partNumber == 1 && index == 0 && pause == 0
                    let edges = samples.withUnsafeMutableBufferPointer { buffer in
                        kv_condition(buffer.baseAddress, buffer.count, opening, last)
                    }
                    let retained = samples.count - edges.skip - edges.drop
                    try await submit(id, audio: samples, start: edges.skip, count: retained, last: last)
                    let sent = DispatchTime.now().uptimeNanoseconds
                    let ms = (generated - started) / 1_000_000
                    let queueMS = (sent - generated) / 1_000_000
                    let detail = "request=\(id) part=\(partNumber) frames=\(retained) raw=\(samples.count) " +
                        "inferenceMs=\(ms) submitMs=\(queueMS) quietFrames=\(edges.longest) " +
                        "leading=\(edges.leading) trailing=\(edges.trailing) skip=\(edges.skip) drop=\(edges.drop) " +
                        "fadeIn=\(edges.fadeIn) fadeOut=\(edges.fadeOut) invalid=\(edges.invalid) overRange=\(edges.overRange)"
                    log.notice("\(detail, privacy: .public)")
                }
            }
            kv_end(raw, id, false)
            report(id, event: "generated")
        } catch is CancellationError {
            // Idempotent if cancellation already retired this generation.
            kv_end(raw, id, true)
        } catch {
            kv_end(raw, id, true)
            let kind = String(describing: type(of: error))
            log.error("request=\(id) synthesis failed type=\(kind, privacy: .public)")
        }
    }
}

@available(macOS 13.0, iOS 16.0, *)
public final class KokoroSynthesisAudioUnit: AVSpeechSynthesisProviderAudioUnit, @unchecked Sendable {
    private let stream: RenderStorage
    private var buses: AUAudioUnitBusArray!
    private let control = NSLock()
    private var generation: UInt64 = 0
    private var producer: Task<Void, Never>?
    private var observer: Task<Void, Never>?

    public override init(componentDescription: AudioComponentDescription,
                         options: AudioComponentInstantiationOptions = []) throws {
        stream = try RenderStorage()
        try super.init(componentDescription: componentDescription, options: options)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: Constants.sampleRate, channels: 1,
                                         interleaved: false) else { throw KokoroEngineError.invalidAudioFormat }
        let bus = try AUAudioUnitBus(format: format)
        buses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [bus])
    }

    public override var outputBusses: AUAudioUnitBusArray { buses }

    public override func allocateRenderResources() throws {
        let f = buses[0].format
        guard f.channelCount == 1, f.commonFormat == .pcmFormatFloat32,
              f.sampleRate == Constants.sampleRate,
              maximumFramesToRender <= RenderStorage.scratchFrames else {
            throw KokoroEngineError.invalidAudioFormat
        }
        try super.allocateRenderResources()
        kv_mode(stream.raw, isRenderingOffline)
    }

    public override var isRenderingOffline: Bool {
        didSet { kv_mode(stream.raw, isRenderingOffline) }
    }

    public override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get {
            let catalogue = Constants.availableVoices.filter { Constants.packagedVoiceIds.contains($0.id) }
            stream.log.notice("Provider catalogue: \(catalogue.count) voices")
            return catalogue.map { item in
                let config = VoiceConfiguration(from: item, isEnabled: true)
                return AVSpeechSynthesisProviderVoice(name: config.displayName, identifier: config.identifier,
                    primaryLanguages: [config.language], supportedLanguages: [config.language])
            }
        }
        set { /* Fixed, verified catalogue. */ }
    }

    public override func synthesizeSpeechRequest(_ request: AVSpeechSynthesisProviderRequest) {
        control.lock()
        retire(reason: "replacement")
        generation &+= 1
        if generation == 0 { generation = 1 }
        let id = generation
        let storage = stream
        let ssml = request.ssmlRepresentation
        let voice = request.voice.identifier.replacingOccurrences(of: Constants.voiceIdentifierPrefix, with: "")
        let url = Bundle(for: type(of: self)).resourceURL
        let offline = isRenderingOffline
        kv_mode(storage.raw, offline)
        kv_begin(storage.raw, id)
        storage.log.notice("request=\(id) voice=\(voice, privacy: .public) offline=\(offline) chars=\(ssml.count)")
        producer = Task.detached(priority: .userInitiated) {
            await storage.produce(id, resource: url, voice: voice, ssml: ssml)
        }
        observer = Task.detached(priority: .utility) {
            var previous: UInt64 = 0
            var reportedDelay = false
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                var stats = KVStats()
                guard kv_stats(storage.raw, id, &stats) else { return }
                if stats.finalNS != 0 { storage.report(id, event: "drained"); return }
                // An observation only. No new timeout or audio-path work.
                if !reportedDelay && stats.produced == 0 && !stats.finished && stats.elapsedNS >= 3_000_000_000 {
                    reportedDelay = true
                    storage.report(id, event: "awaiting-first-frames")
                }
                if stats.padding != previous {
                    storage.report(id, event: "underrun")
                    previous = stats.padding
                }
            }
        }
        control.unlock()

        // Offline hosts can wait for subsequent samples at render time.
        // Otherwise prepare a bounded request or one minute of look-ahead.
        // The wall budget is a control-thread fail-safe, never a render wait.
        kv_prime(storage.raw, id, 60 * RenderStorage.sampleRate, 20000)
        storage.report(id, event: "primed")
    }

    private func retire(reason: String) {
        if producer != nil { stream.report(generation, event: "retired reason=\(reason)") }
        kv_cancel(stream.raw)
        producer?.cancel()
        observer?.cancel()
        producer = nil
        observer = nil
    }

    private func stop(_ reason: String) {
        control.lock()
        retire(reason: reason)
        control.unlock()
    }

    public override func cancelSpeechRequest() {
        stop("cancel")
    }

    public override func reset() {
        stop("reset")
        super.reset()
    }

    public override func deallocateRenderResources() {
        stop("deallocate")
        super.deallocateRenderResources()
    }

    deinit {
        kv_cancel(stream.raw)
        producer?.cancel()
        observer?.cancel()
    }

    public override var internalRenderBlock: AUInternalRenderBlock {
        let storage = stream
        return { flags, _, count, bus, buffers, _, _ in
            guard bus == 0, count <= RenderStorage.scratchFrames else { return kAudio_ParamError }
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard list.count == 1 else { return kAudio_ParamError }
            let bytes = count * UInt32(MemoryLayout<Float>.stride)
            if list[0].mData == nil {
                list[0].mData = UnsafeMutableRawPointer(storage.scratch)
            } else if list[0].mDataByteSize < bytes {
                return kAudio_ParamError
            }
            guard let out = list[0].mData?.assumingMemoryBound(to: Float.self) else { return kAudio_ParamError }
            let read = kv_render(storage.raw, out, count, flags.pointee.rawValue)
            list[0].mDataByteSize = bytes
            if read.complete && !read.stale && kv_current(storage.raw, read.generation) {
                flags.pointee.insert(.offlineUnitRenderAction_Complete)
            }
            return noErr
        }
    }
}

// MARK: - Factory Function

/// Factory class for creating KokoroSynthesisAudioUnit instances
/// This is referenced in the extension's Info.plist
@available(macOS 13.0, iOS 16.0, *)
@objc
public class KokoroSynthesisAudioUnitFactory: NSObject, AUAudioUnitFactory {

    /// Required by AUAudioUnitFactory protocol
    /// Creates audio unit instances when requested by the system
    @objc
    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        return try KokoroSynthesisAudioUnit(componentDescription: componentDescription)
    }

    /// Required by NSExtensionRequestHandling protocol (inherited through AUAudioUnitFactory)
    @objc
    public func beginRequest(with context: NSExtensionContext) {
        // Audio Unit extensions don't use this method directly
        // The system uses createAudioUnit(with:) instead
    }
}

// MARK: - Audio Unit View Controller (Optional)

#if os(macOS) && canImport(CoreAudioKit)
/// Optional view controller for the audio unit
/// Can be used for debugging or configuration UI
@available(macOS 13.0, *)
public class KokoroSynthesisAudioUnitViewController: AUViewController {

    public override func viewDidLoad() {
        super.viewDidLoad()

        // Add minimal UI for debugging if needed
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
}
#endif
