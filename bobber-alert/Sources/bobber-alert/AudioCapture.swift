import Foundation
import ScreenCaptureKit
import CoreMedia
import AudioToolbox

enum CaptureError: Error, CustomStringConvertible {
    case noDisplay
    case appNotFound(String, available: [String])

    var description: String {
        switch self {
        case .noDisplay:
            return "No display available for capture."
        case let .appNotFound(name, available):
            return "No running application matching \"\(name)\". Running apps:\n  "
                + available.joined(separator: "\n  ")
        }
    }
}

/// Captures audio (read-only) from a single app — or the whole system with --all-audio —
/// via ScreenCaptureKit, down-mixes to mono Float, and feeds the detector.
final class AudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let config: Config
    private let detector: SplashDetector
    private let audioQueue = DispatchQueue(label: "bobber-alert.audio")
    private let videoQueue = DispatchQueue(label: "bobber-alert.video")
    private var stream: SCStream?
    private var mono: [Float] = []
    private var loggedFormat = false

    init(config: Config, detector: SplashDetector) {
        self.config = config
        self.detector = detector
    }

    static let wowBundlePrefix = "com.blizzard.worldofwarcraft"

    /// Picks the app(s) to capture. com.apple.* helpers (e.g. "AutoFill (Wow)") are never matched.
    /// - name given: case-insensitive substring of the app name or bundle id.
    /// - default: bundle id prefix com.blizzard.worldofwarcraft; only if none is running,
    ///   fall back to an app name containing "wow" or "warcraft".
    static func matchApps(_ apps: [SCRunningApplication], name: String?) -> [SCRunningApplication] {
        let candidates = apps.filter { !$0.bundleIdentifier.lowercased().hasPrefix("com.apple.") }
        if let name {
            let needle = name.lowercased()
            return candidates.filter {
                $0.applicationName.lowercased().contains(needle)
                    || $0.bundleIdentifier.lowercased().contains(needle)
            }
        }
        let byBundle = candidates.filter { $0.bundleIdentifier.lowercased().hasPrefix(wowBundlePrefix) }
        if !byBundle.isEmpty { return byBundle }
        return candidates.filter {
            let n = $0.applicationName.lowercased()
            return n.contains("wow") || n.contains("warcraft")
        }
    }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }

        let filter: SCContentFilter
        if config.allAudio {
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            Log.info("Capturing ALL system audio (--all-audio)")
        } else {
            let matches = Self.matchApps(content.applications, name: config.appName)
            guard !matches.isEmpty else {
                let names = Set(content.applications
                    .filter { !$0.applicationName.isEmpty }
                    .map { "\($0.applicationName) (\($0.bundleIdentifier))" }).sorted()
                throw CaptureError.appNotFound(config.appName ?? "World of Warcraft", available: names)
            }
            for app in matches {
                Log.info("Listening to \"\(app.applicationName)\" (\(app.bundleIdentifier), pid \(app.processID))")
            }
            filter = SCContentFilter(display: display, including: matches, exceptingWindows: [])
        }

        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48_000
        cfg.channelCount = 2
        // SCStream requires a video size; keep it as cheap as possible.
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        cfg.queueDepth = 3
        cfg.showsCursor = false

        let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        // A screen output avoids "stream output NOT found" log spam; frames are discarded.
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        try await stream.startCapture()
        self.stream = stream
        Log.info("Audio capture started")
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.error("Capture stream stopped: \(error.localizedDescription)")
        exit(1)
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        handleAudio(sampleBuffer)
    }

    private func handleAudio(_ sbuf: CMSampleBuffer) {
        guard let fmt = CMSampleBufferGetFormatDescription(sbuf),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmt) else { return }
        let asbd = asbdPtr.pointee
        let frames = CMSampleBufferGetNumSamples(sbuf)
        guard frames > 0 else { return }

        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let bits = Int(asbd.mBitsPerChannel)
        let channels = max(1, Int(asbd.mChannelsPerFrame))

        if !loggedFormat {
            loggedFormat = true
            Log.debug("audio format: \(Int(asbd.mSampleRate)) Hz, \(channels) ch, \(bits)-bit \(isFloat ? "float" : "int"), \(nonInterleaved ? "non-interleaved" : "interleaved")")
        }
        guard (isFloat && bits == 32) || (!isFloat && bits == 16) else {
            Log.warn("Unsupported audio format (\(bits)-bit, float=\(isFloat))")
            return
        }

        var sizeNeeded = 0
        var status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sbuf, bufferListSizeNeededOut: &sizeNeeded, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard status == noErr, sizeNeeded > 0 else { return }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: sizeNeeded, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let ablPtr = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var blockBuffer: CMBlockBuffer?
        status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sbuf, bufferListSizeNeededOut: nil, bufferListOut: ablPtr, bufferListSize: sizeNeeded,
            blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &blockBuffer)
        guard status == noErr else {
            Log.debug("CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer failed: \(status)")
            return
        }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        if mono.count != frames { mono = [Float](repeating: 0, count: frames) }
        else { for i in 0..<frames { mono[i] = 0 } }

        // Down-mix all channels to mono.
        var totalChannels = 0
        for buf in buffers {
            guard let data = buf.mData else { continue }
            let chInBuf = max(1, Int(buf.mNumberChannels))
            let bytesPerSample = bits / 8
            let n = min(frames, Int(buf.mDataByteSize) / (bytesPerSample * chInBuf))
            mono.withUnsafeMutableBufferPointer { out in
                if isFloat {
                    let p = data.assumingMemoryBound(to: Float.self)
                    for i in 0..<n {
                        var acc: Float = 0
                        for c in 0..<chInBuf { acc += p[i * chInBuf + c] }
                        out[i] += acc
                    }
                } else {
                    let p = data.assumingMemoryBound(to: Int16.self)
                    for i in 0..<n {
                        var acc: Float = 0
                        for c in 0..<chInBuf { acc += Float(p[i * chInBuf + c]) / 32768 }
                        out[i] += acc
                    }
                }
            }
            totalChannels += chInBuf
        }
        guard totalChannels > 0 else { return }
        let scale = 1 / Float(totalChannels)
        mono.withUnsafeMutableBufferPointer { out in
            for i in 0..<out.count { out[i] *= scale }
            detector.process(mono: UnsafeBufferPointer(out), sampleRate: asbd.mSampleRate)
        }
    }
}
