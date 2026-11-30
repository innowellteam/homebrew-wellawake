import AVFoundation
import ScreenCaptureKit

// `wellawake record`: records the Virtual Screen through ScreenCaptureKit, which follows the screen
// itself rather than a screen number, so closing or opening the lid doesn't stop it. If macOS stops
// the capture anyway, it starts again on the same screen and the file holds the last frame meanwhile.
//
// While macOS rearranges the screens the file also holds the last frame, so other windows never get
// into it. The first time the lid closes with WellAwake's lid screen standing in, macOS makes the
// Virtual Screen the main screen and moves every window and the menu bar onto it, until WellAwake
// puts them back (fixLidClosedLayout in VirtualScreenControl.swift).
//
// Screen recording permission belongs to the app this runs from, such as the terminal.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    static let fps: Int32 = 30
    // How long to keep trying to restart a stopped capture before saving what there is.
    static let restartWindow: TimeInterval = 30
    // How long the file holds after each rearrangement of the screens, for the windows to settle.
    static let settleTime: TimeInterval = 1
    // The longest a rearrangement holds it if macOS never says it has finished.
    static let longestChange: TimeInterval = 10
    // How long to wait for the Virtual Screen's windows to come back before recording it as it is.
    static let windowsBackWindow: TimeInterval = 20

    let output: URL
    var display: CGDirectDisplayID
    let queue = DispatchQueue(label: "org.innowell.wellawake.record")
    var stream: SCStream?
    var screenshotTask: Task<Void, Never>?
    var writer: AVAssetWriter?
    var input: AVAssetWriterInput?
    var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    // The newest frame, written again on every tick until the screen changes, for a steady 30 fps.
    var latest: CVPixelBuffer?
    var started: Date?
    var lastFrame: Int64 = -1
    var ticker: DispatchSourceTimer?
    var watcher: DispatchSourceTimer?
    var stoppedAt: Date?
    var stopping = false
    var signalSources: [DispatchSourceSignal] = []
    // Holding: until a second after the screens were last rearranged, and from when the Virtual
    // Screen became the main screen until the windows that were on it before are back and those that
    // were elsewhere have gone again. Windows opened meanwhile, such as by an agent, don't count.
    var holdUntil = Date.distantPast
    var mainSince: Date?
    var ownWindows = Set<CGWindowID>()
    var otherWindows = Set<CGWindowID>()
    var warnedOthers = false
    var wasHolding = false
    // What the capture records, for `refreshFrame`.
    var filter: SCContentFilter?
    var config: SCStreamConfiguration?

    init(output: URL, display: CGDirectDisplayID) {
        self.output = output
        self.display = display
    }

    // On the main thread, before NSApp.run, which `screensChanging` needs.
    func start(seconds: TimeInterval?) {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            source.setEventHandler { [unowned self] in finish(status: 0) }
            source.resume()
            signalSources.append(source)
        }
        if let seconds { queue.asyncAfter(deadline: .now() + seconds) { [unowned self] in finish(status: 0) } }
        CGDisplayRegisterReconfigurationCallback({ _, flags, recorder in
            Unmanaged<ScreenRecorder>.fromOpaque(recorder!).takeUnretainedValue().screensChanging(starting: flags.contains(.beginConfigurationFlag))
        }, Unmanaged.passUnretained(self).toOpaque())
        queue.async { [self] in
            let windows = windowsOnScreen()
            (ownWindows, otherWindows) = (windows.here, windows.all.subtracting(windows.here))
            let watcher = DispatchSource.makeTimerSource(queue: queue)
            watcher.schedule(deadline: .now(), repeating: 0.5)
            watcher.setEventHandler { [unowned self] in checkScreens() }
            watcher.resume()
            self.watcher = watcher
            startCapture()
        }
    }

    // On the main thread, at the start and end of each rearrangement, which can take a couple of
    // seconds. Holds until it ends and a second after.
    func screensChanging(starting: Bool) {
        queue.async { [self] in holdUntil = Date().addingTimeInterval(starting ? Self.longestChange : Self.settleTime) }
    }

    var holding: Bool { Date() < holdUntil || mainSince != nil || CGDisplayIsMain(display) != 0 }

    // On `queue`, every half second.
    func checkScreens() {
        guard !stopping else { return }
        defer {
            if wasHolding, !holding { refreshFrame() }
            wasHolding = holding
        }
        let main = CGDisplayIsMain(display) != 0
        if main, mainSince == nil {
            mainSince = Date()
            fputs("wellawake: holding the recording while macOS has the Virtual Screen as the main screen, with other windows on it\n", stderr)
        }
        let windows = windowsOnScreen()
        guard let since = mainSince else {
            if Date() >= holdUntil { (ownWindows, otherWindows) = (windows.here, windows.all.subtracting(windows.here)) }
            return
        }
        guard !main, Date() >= holdUntil else { return }
        let late = Date().timeIntervalSince(since) > Self.windowsBackWindow
        // Others still here would be recorded, so keep holding however long that takes.
        let others = otherWindows.intersection(windows.here)
        guard others.isEmpty else {
            if late, !warnedOthers {
                warnedOthers = true
                fputs("wellawake: still holding the recording, as \(others.count) of the Mac's other windows \(others.count == 1 ? "is" : "are") still on the Virtual Screen. WellAwake moves them off when it has Accessibility permission (System Settings > Privacy & Security > Accessibility), or move them off yourself.\n", stderr)
            }
            return
        }
        // Windows closed meanwhile don't count.
        if ownWindows.intersection(windows.all).isSubset(of: windows.here) {
            mainSince = nil
            warnedOthers = false
            fputs("wellawake: the windows are back, recording again\n", stderr)
        } else if late {
            mainSince = nil
            warnedOthers = false
            fputs("wellawake: the Virtual Screen's windows didn't come back within \(Int(Self.windowsBackWindow)) seconds, so recording it as it is. WellAwake moves them back when it has Accessibility permission (System Settings > Privacy & Security > Accessibility).\n", stderr)
        }
    }

    // On `queue`. A frame of the screen as it is now, after holding: a stream sends one only when the
    // picture changes, and those that came while holding were dropped.
    func refreshFrame() {
        guard let filter, let config else { return }
        guard #available(macOS 14, *) else { return }
        Task {
            guard let frame = try? await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config).imageBuffer else { return }
            queue.async { [self] in received(frame) }
        }
    }

    // The ordinary app windows on screen, and those on the Virtual Screen.
    func windowsOnScreen() -> (all: Set<CGWindowID>, here: Set<CGWindowID>) {
        let bounds = CGDisplayBounds(display)
        var all = Set<CGWindowID>(), here = Set<CGWindowID>()
        for info in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard (info[kCGWindowLayer as String] as? Int) == 0, let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let frame = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: frame as CFDictionary) else { continue }
            all.insert(number)
            if bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) { here.insert(number) }
        }
        return (all, here)
    }

    // On `queue`.
    func startCapture() {
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let display = self.display
                guard let screen = content.displays.first(where: { $0.displayID == display }) else {
                    throw RecordError("the Virtual Screen is gone")
                }
                let mode = CGDisplayCopyDisplayMode(display)
                let config = SCStreamConfiguration()
                config.width = mode?.pixelWidth ?? screen.width
                config.height = mode?.pixelHeight ?? screen.height
                config.minimumFrameInterval = CMTime(value: 1, timescale: Self.fps)
                config.showsCursor = false
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.queueDepth = 6
                let filter = SCContentFilter(display: screen, excludingWindows: [])
                // Before macOS 27, a stream of a virtual screen can show a real one instead (WatchWindow.swift),
                // so take screenshots one after another. Checked on macOS 27.2 that the stream shows the right one.
                if #available(macOS 14, *), !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)) {
                    try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
                    queue.async { [self] in
                        guard !stopping else { return }
                        captureStarted(config, again: screenshotTask != nil)
                        (self.filter, self.config) = (filter, config)
                        screenshotTask = Task { await takeScreenshots(filter, config) }
                    }
                    return
                }
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try await stream.startCapture()
                queue.async { [self] in
                    guard !stopping else { stream.stopCapture(); return }
                    captureStarted(config, again: self.stream != nil)
                    (self.stream, self.filter, self.config) = (stream, filter, config)
                }
            } catch {
                queue.async { [self] in captureFailed(error) }
            }
        }
    }

    // On `queue`.
    func captureStarted(_ config: SCStreamConfiguration, again: Bool) {
        if again {
            fputs("wellawake: recording again\n", stderr)
        } else {
            fputs("Recording the Virtual Screen (\(config.width)x\(config.height)) to \(output.path). Stop with Ctrl-C or kill -INT \(getpid()).\n", stderr)
        }
        stoppedAt = nil
    }

    @available(macOS 14, *)
    func takeScreenshots(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async {
        while !Task.isCancelled {
            let taken = Date()
            do {
                let shot = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
                guard let frame = shot.imageBuffer else { continue }
                queue.async { [self] in received(frame) }
            } catch {
                queue.async { [self] in
                    screenshotTask?.cancel()
                    captureFailed(error)
                }
                return
            }
            let wait = 1 / Double(Self.fps) - Date().timeIntervalSince(taken)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        }
    }

    // On `queue`.
    func captureFailed(_ error: Error) {
        guard !stopping else { return }
        if (error as NSError).domain == SCStreamErrorDomain, (error as NSError).code == SCStreamError.userDeclined.rawValue {
            fputs("wellawake: macOS hasn't allowed screen recording for the app this ran from (such as your terminal). Allow it in System Settings > Privacy & Security > Screen & System Audio Recording, then restart that app.\n", stderr)
            finish(status: 1)
            return
        }
        if stream == nil, screenshotTask == nil, writer == nil {
            fputs("wellawake: couldn't start recording: \(error.localizedDescription)\n", stderr)
            finish(status: 1)
            return
        }
        let since = stoppedAt ?? Date()
        if stoppedAt == nil {
            stoppedAt = since
            fputs("wellawake: the capture stopped (\(error.localizedDescription)), starting it again\n", stderr)
        }
        guard Date().timeIntervalSince(since) < Self.restartWindow else {
            fputs("wellawake: couldn't restart the capture for \(Int(Self.restartWindow)) seconds, so saving what there is\n", stderr)
            finish(status: 1)
            return
        }
        queue.asyncAfter(deadline: .now() + 1) { [self] in
            guard !stopping else { return }
            if let screen = virtualScreenDisplay() { display = screen }
            startCapture()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in
            guard stream === self.stream else { return }
            captureFailed(error)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let frame = sampleBuffer.imageBuffer else { return }
        received(frame)
    }

    // On `queue`.
    func received(_ frame: CVPixelBuffer) {
        guard !stopping, !holding else { return }
        latest = frame
        if writer == nil { startWriting(width: CVPixelBufferGetWidth(frame), height: CVPixelBufferGetHeight(frame)) }
    }

    // On `queue`, at the first frame.
    func startWriting(width: Int, height: Int) {
        do {
            let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 16_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoExpectedSourceFrameRateKey: Self.fps,
                    AVVideoMaxKeyFrameIntervalKey: Self.fps * 2,
                ] as [String: Any],
            ])
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            guard writer.canAdd(input) else { throw RecordError("can't write H.264 video to \(output.path)") }
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? RecordError("can't write to \(output.path)") }
            writer.startSession(atSourceTime: .zero)
            (self.writer, self.input, self.adaptor, started) = (writer, input, adaptor, Date())
        } catch {
            fputs("wellawake: \(error.localizedDescription)\n", stderr)
            finish(status: 1)
            return
        }
        let ticker = DispatchSource.makeTimerSource(queue: queue)
        ticker.schedule(deadline: .now(), repeating: 1 / Double(Self.fps), leeway: .milliseconds(2))
        ticker.setEventHandler { [unowned self] in writeFrame() }
        ticker.resume()
        self.ticker = ticker
    }

    // On `queue`. Frames are numbered by the clock, so the video keeps real time even if a tick is late.
    func writeFrame() {
        guard let started, let latest, let input, let adaptor, input.isReadyForMoreMediaData else { return }
        let frame = Int64(Date().timeIntervalSince(started) * Double(Self.fps))
        guard frame > lastFrame else { return }
        if adaptor.append(latest, withPresentationTime: CMTime(value: frame, timescale: Self.fps)) {
            lastFrame = frame
        } else {
            fputs("wellawake: couldn't write a frame: \(writer?.error?.localizedDescription ?? "unknown error")\n", stderr)
            finish(status: 1)
        }
    }

    // On `queue`.
    func finish(status: Int32) {
        guard !stopping else { return }
        stopping = true
        ticker?.cancel()
        watcher?.cancel()
        screenshotTask?.cancel()
        stream?.stopCapture()
        guard let writer, let input, writer.status == .writing else {
            if status == 0 { fputs("wellawake: stopped before the first frame, so nothing was saved\n", stderr) }
            exit(status == 0 ? 1 : status)
        }
        // The last frame again, so the video lasts until the moment it was stopped.
        writeFrame()
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: lastFrame + 1, timescale: Self.fps))
        writer.finishWriting { [self] in
            guard writer.status == .completed else {
                fputs("wellawake: couldn't save \(output.path): \(writer.error?.localizedDescription ?? "unknown error")\n", stderr)
                exit(1)
            }
            fputs(String(format: "Saved %@ (%.1f seconds)\n", output.path, Double(lastFrame + 1) / Double(Self.fps)), stderr)
            exit(status)
        }
    }
}

struct RecordError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
