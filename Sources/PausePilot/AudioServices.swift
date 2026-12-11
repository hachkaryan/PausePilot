import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreAudio
import Foundation
import os

private let pausePilotLog = Logger(subsystem: "com.pausepilot.app", category: "audio")

enum PlaybackState: Equatable {
    case playing
    case notPlaying
    case unknown
}

enum MusicSource: String, CaseIterable, Hashable {
    case yandexMusic
    case spotify

    var bundleID: String {
        switch self {
        case .yandexMusic: "ru.yandex.desktop.music"
        case .spotify: "com.spotify.client"
        }
    }

    var displayName: String {
        switch self {
        case .yandexMusic: "Яндекс Музыка"
        case .spotify: "Spotify"
        }
    }

    var runningApplication: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    var isRunning: Bool { runningApplication != nil }

    var isOutputtingAudio: Bool {
        guard let pid = runningApplication?.processIdentifier else { return false }
        return CoreAudioProcess.isRunningOutput(pid: pid)
    }

    var playbackState: PlaybackState {
        switch self {
        case .yandexMusic:
            guard isRunning else { return .notPlaying }
            return isOutputtingAudio ? .playing : .notPlaying
        case .spotify:
            return SpotifyController.playbackState()
        }
    }

    var isPlaying: Bool { playbackState == .playing }
}

private enum SpotifyController {
    static var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: MusicSource.spotify.bundleID).first != nil
    }

    static func playbackState() -> PlaybackState {
        guard isRunning else { return .notPlaying }
        // Spotify's Core Audio process keeps an output stream open while the
        // player is paused, so the process-output flag cannot tell playback
        // from silence. Ask the player directly instead. The raw player state
        // is a four-character code ("kPSP"), so coerce it to text.
        let result = execute("(get player state) as text")
        guard result.succeeded, let state = result.value else { return .unknown }
        switch state {
        case "playing": return .playing
        case "paused", "stopped": return .notPlaying
        default: return .unknown
        }
    }

    @discardableResult
    static func execute(_ command: String) -> (succeeded: Bool, value: String?) {
        guard isRunning else {
            pausePilotLog.error("Spotify is not running")
            return (false, nil)
        }
        let source = "tell application id \"com.spotify.client\" to \(command)"
        guard let script = NSAppleScript(source: source) else {
            pausePilotLog.error("Could not create Spotify AppleScript")
            return (false, nil)
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let number = error["NSAppleScriptErrorNumber"] as? Int ?? 0
            let message = error["NSAppleScriptErrorMessage"] as? String ?? "unknown error"
            pausePilotLog.error("Spotify command failed (\(number)): \(message, privacy: .public)")
            return (false, nil)
        }
        return (true, result.stringValue)
    }
}

final class MediaController {
    private var pausedSources: Set<MusicSource> = []

    @discardableResult
    func pauseForTesting() -> (playing: [MusicSource], paused: [MusicSource], unknown: [MusicSource]) {
        let playing = playingSources()
        guard !playing.isEmpty else {
            let unknown = MusicSource.allCases.filter { $0.playbackState == .unknown }
            pausePilotLog.info("Pause test: no music source is playing")
            return ([], [], unknown)
        }
        let paused = playing.filter { pause($0) }
        return (playing, paused, [])
    }

    @discardableResult
    func pauseIfPlaying() -> [MusicSource] {
        let playing = playingSources()
        guard !playing.isEmpty else {
            pausePilotLog.error("No playing music source found")
            return []
        }
        let paused = playing.filter { pause($0) }
        pausedSources.formUnion(paused)
        if paused.isEmpty {
            pausePilotLog.error("Could not pause any music source")
        } else {
            pausePilotLog.info("Music paused: \(paused.map(\.displayName).joined(separator: ", "), privacy: .public)")
        }
        return paused
    }

    @discardableResult
    func resumeIfNeeded() -> Bool {
        guard !pausedSources.isEmpty else { return false }
        for source in Array(pausedSources) {
            if resume(source) {
                pausedSources.remove(source)
                pausePilotLog.info("Music resumed: \(source.displayName, privacy: .public)")
            } else {
                pausePilotLog.error("Could not resume \(source.displayName, privacy: .public)")
            }
        }
        return pausedSources.isEmpty
    }

    private func postPlayPauseToYandex() -> Bool {
        guard let yandex = NSRunningApplication.runningApplications(withBundleIdentifier: "ru.yandex.desktop.music").first else {
            pausePilotLog.error("Yandex Music is not running")
            return false
        }
        // Post directly to Yandex's process so Telegram cannot consume the
        // global media event as the current frontmost application.
        var posted = postPlayPause(to: yandex.processIdentifier)
        if !posted {
            // Fallback for macOS builds where process-targeted media events
            // are ignored: briefly activate Yandex and retry globally.
            let previous = NSWorkspace.shared.frontmostApplication
            if yandex.activate(options: []) {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
                posted = postPlayPause()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
                if let previous, previous.processIdentifier != yandex.processIdentifier {
                    previous.activate(options: [])
                }
            }
        }
        pausePilotLog.info("Yandex Music targeted media key posted: \(posted, privacy: .public)")
        return posted
    }

    private func pressYandexButton(titles: [String], playerOnly: Bool = false) -> Bool {
        let trustedOptions = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(trustedOptions) else {
            pausePilotLog.error("Accessibility permission is required to control Yandex Music")
            return false
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "ru.yandex.desktop.music").first else {
            pausePilotLog.error("Yandex Music is not running")
            return false
        }

        let application = AXUIElementCreateApplication(app.processIdentifier)
        // Yandex Music is an Electron app. Its HTML player controls are only
        // exposed after requesting the enhanced accessibility tree.
        _ = AXUIElementSetAttributeValue(
            application,
            "AXEnhancedUserInterface" as CFString,
            kCFBooleanTrue
        )
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else {
            pausePilotLog.error("Could not read Yandex Music accessibility tree")
            return false
        }

        for window in windows {
            let root: AXUIElement
            if playerOnly {
                guard let player = findElement(in: window, matching: "Плеер", depth: 0) else { continue }
                root = player
            } else {
                root = window
            }
            if let button = findButton(in: root, titles: titles, depth: 0),
               AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
                return true
            }
        }
        pausePilotLog.error("Yandex Music playback button was not found")
        return false
    }

    private func findElement(in element: AXUIElement, matching text: String, depth: Int) -> AXUIElement? {
        guard depth < 24 else { return nil }
        var titleValue: CFTypeRef?
        var descriptionValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue)
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descriptionValue)
        let explicitTitle = titleValue as? String
        let label = (explicitTitle?.isEmpty == false ? explicitTitle : nil) ?? (descriptionValue as? String)
        if label == text { return element }

        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let children = childrenValue as? [AXUIElement] else { return nil }
        for child in children {
            if let result = findElement(in: child, matching: text, depth: depth + 1) {
                return result
            }
        }
        return nil
    }

    private func findButton(in element: AXUIElement, titles: [String], depth: Int) -> AXUIElement? {
        guard depth < 24 else { return nil }
        var roleValue: CFTypeRef?
        var titleValue: CFTypeRef?
        var descriptionValue: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
        AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleValue)
        AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descriptionValue)

        let role = roleValue as? String
        let explicitTitle = titleValue as? String
        let title = (explicitTitle?.isEmpty == false ? explicitTitle : nil) ?? (descriptionValue as? String)
        if role == kAXButtonRole as String, let title, titles.contains(title) {
            return element
        }

        var childrenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
              let children = childrenValue as? [AXUIElement] else { return nil }
        for child in children {
            if let result = findButton(in: child, titles: titles, depth: depth + 1) {
                return result
            }
        }
        return nil
    }

    @discardableResult
    private func postPlayPause(to targetPID: pid_t? = nil) -> Bool {
        if targetPID == nil {
            let trustedOptions = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            guard AXIsProcessTrustedWithOptions(trustedOptions) else {
                pausePilotLog.error("Accessibility permission is required to send Play/Pause")
                return false
            }
        }
        let keyCode = Int32(NX_KEYTYPE_PLAY)
        let keyDown = Int32(0xA)
        let keyUp = Int32(0xB)
        var posted = 0
        for state in [keyDown, keyUp] {
            let data1 = (keyCode << 16) | (state << 8)
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: 0xA00),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: Int(data1),
                data2: -1
            ) else { continue }
            guard let cgEvent = event.cgEvent else { continue }
            if let targetPID {
                cgEvent.postToPid(targetPID)
            } else {
                cgEvent.post(tap: .cghidEventTap)
            }
            posted += 1
        }
        return posted == 2
    }

    private func playingSources() -> [MusicSource] {
        MusicSource.allCases.filter { $0.isPlaying }
    }

    private func pause(_ source: MusicSource) -> Bool {
        switch source {
        case .yandexMusic:
            return pressYandexButton(titles: ["Пауза"], playerOnly: true) || postPlayPauseToYandex()
        case .spotify:
            guard runSpotifyCommand("pause") else { return false }
            pausePilotLog.info("Spotify pause command completed")
            return true
        }
    }

    private func resume(_ source: MusicSource) -> Bool {
        switch source {
        case .yandexMusic:
            return pressYandexButton(titles: ["Воспроизведение", "Воспроизвести", "Продолжить"], playerOnly: true) || postPlayPauseToYandex()
        case .spotify:
            guard runSpotifyCommand("play") else { return false }
            pausePilotLog.info("Spotify play command completed")
            return true
        }
    }

    private func runSpotifyCommand(_ command: String) -> Bool {
        let result = SpotifyController.execute(command)
        if result.succeeded {
            pausePilotLog.info("Spotify command completed: \(command, privacy: .public)")
        }
        return result.succeeded
    }
}

@available(macOS 14.2, *)
final class TelegramAudioMonitor {
    private let threshold: Double
    private let onActivity: @Sendable (Bool) -> Void
    private var tap: TelegramProcessTap?
    private var pollTimer: DispatchSourceTimer?
    private var active = false
    private var loudAccumulatedNanoseconds: UInt64 = 0
    private var firstLoudNanoseconds: UInt64 = 0
    private var lastLoudNanoseconds: UInt64 = 0
    private var episodePeakRMS: Double = 0
    private var outputSinceNanoseconds: UInt64 = 0
    private var lastOutputTrueNanoseconds: UInt64 = 0
    private var axActive = false
    private var axInactivePolls = 0
    private let lock = NSLock()
    private let monitorQueue = DispatchQueue(label: "com.pausepilot.monitor", qos: .userInitiated)
    private var telegramPID: pid_t?
    private var telegramOutputRunning = false

    // A voice message is confirmed after ~250 ms of accumulated loud audio
    // spread over at least a 500 ms span. Measured on a real Mac: voice RMS
    // bursts reach roughly 0.015...0.045 sustained over seconds, peak
    // ~0.034 in the latest test, while the Telegram send whoosh produced
    // no comparable sustained energy (peak < 0.015) even though its
    // process-output flag lingered ~2.5 s. A single short UI burst fails
    // the span requirement; speech passes it quickly.
    private static let confirmLoudNanoseconds: UInt64 = 250_000_000
    private static let confirmSpanNanoseconds: UInt64 = 500_000_000
    private static let loudGapCapNanoseconds: UInt64 = 300_000_000
    // Safety net for builds where the tap delivers no usable buffers:
    // continuous process output this long cannot be a UI sound.
    private static let fallbackOutputNanoseconds: UInt64 = 3_000_000_000
    // Threshold-independent fast path: if Telegram's output has been
    // continuous for 0.5 s and the tap saw real speech-level energy in
    // this episode, confirm immediately. The send whoosh peaks below
    // 0.015 RMS, while measured voice peaks reach 0.03...0.045.
    private static let peakConfirmOutputNanoseconds: UInt64 = 500_000_000
    private static let peakConfirmRMS: Double = 0.018
    private static let silenceNanoseconds: UInt64 = 450_000_000
    private static let outputQuietNanoseconds: UInt64 = 250_000_000
    // Hard cap on perceived resume delay: if the tap has been silent this
    // long, resume even if Telegram's output flag is still lingering.
    // Measured output-flag lag after the last loud buffer is ~0.5 s, and
    // mid-voice output flicker is ~150 ms, so 250 ms quiet is safe there;
    // the hard cap only fires on unusually long speech pauses.
    private static let hardSilenceNanoseconds: UInt64 = 900_000_000

    init(threshold: Double, onActivity: @escaping @Sendable (Bool) -> Void) {
        // Real speech RMS from the tap is far below the old 0.05...0.6
        // slider scale, so clamp into the range that actually occurs.
        self.threshold = min(max(threshold, 0.005), 0.030)
        self.onActivity = onActivity
    }

    func start() {
        guard pollTimer == nil else { return }
        pausePilotLog.info("Telegram monitor started")
        let timer = DispatchSource.makeTimerSource(queue: monitorQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.poll() }
        pollTimer = timer
        timer.resume()
    }

    func stop() {
        pollTimer?.cancel()
        pollTimer = nil
        monitorQueue.sync {
            tap?.stop()
            tap = nil
            telegramPID = nil
        }
        setActive(false)
    }

    private func poll() {
        guard let process = TelegramProcessLocator.find() else {
            pausePilotLog.debug("Telegram process not found")
            tap?.stop()
            tap = nil
            telegramPID = nil
            telegramOutputRunning = false
            setActive(false)
            return
        }
        if telegramPID != process {
            pausePilotLog.info("Binding Telegram audio tap to pid \(process)")
            tap?.stop()
            let newTap = TelegramProcessTap(process: process) { [weak self] level in
                self?.levelChanged(level)
            }
            guard newTap.start() else {
                pausePilotLog.error("Telegram audio tap failed to start")
                setActive(false)
                return
            }
            tap = newTap
            telegramPID = process
            setActive(false)
        }

        let outputRunning = CoreAudioProcess.isRunningOutput(pid: process)
        if outputRunning != telegramOutputRunning {
            telegramOutputRunning = outputRunning
            let state = outputRunning ? "active" : "quiet"
            pausePilotLog.info("Telegram output state changed: \(state, privacy: .public)")
        }
        evaluateOutputState(outputRunning)
        evaluateAccessibilityPlayer(pid: process)
    }

    /// Called from the 100 ms poll. Tracks how long Telegram's process
    /// output has been continuously running and ends the voice state once
    /// both the tap stream and the process output have gone quiet.
    private func evaluateOutputState(_ outputRunning: Bool) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        if outputRunning {
            if outputSinceNanoseconds == 0 { outputSinceNanoseconds = now }
            lastOutputTrueNanoseconds = now
            if !active,
               now &- outputSinceNanoseconds >= Self.peakConfirmOutputNanoseconds,
               episodePeakRMS >= Self.peakConfirmRMS {
                active = true
                pausePilotLog.info("Telegram voice audio confirmed (peak RMS=\(self.episodePeakRMS), sustained output)")
                let callback = onActivity
                lock.unlock()
                DispatchQueue.main.async { callback(true) }
                return
            }
            if !active, now &- outputSinceNanoseconds >= Self.fallbackOutputNanoseconds {
                active = true
                pausePilotLog.info("Telegram voice audio confirmed (sustained process output, peak RMS=\(self.episodePeakRMS))")
                let callback = onActivity
                lock.unlock()
                DispatchQueue.main.async { callback(true) }
                return
            }
        } else {
            outputSinceNanoseconds = 0
        }

        let silenceElapsed = lastLoudNanoseconds == 0
            || now &- lastLoudNanoseconds >= Self.silenceNanoseconds
        let outputQuietElapsed = lastOutputTrueNanoseconds > 0
            && now &- lastOutputTrueNanoseconds >= Self.outputQuietNanoseconds
        let hardSilenceElapsed = lastLoudNanoseconds > 0
            && now &- lastLoudNanoseconds >= Self.hardSilenceNanoseconds
        let shouldDeactivate = active && !axActive
            && (hardSilenceElapsed || (silenceElapsed && outputQuietElapsed))
        if shouldDeactivate {
            resetEpisodeLocked()
            lastOutputTrueNanoseconds = 0
            active = false
            pausePilotLog.info("Telegram audio became quiet")
            let callback = onActivity
            lock.unlock()
            DispatchQueue.main.async { callback(false) }
            return
        }

        // An episode that never confirmed (e.g. a UI sound) is discarded
        // once the tap stream and process output have both gone quiet.
        let episodeStale = outputSinceNanoseconds == 0
            && (lastLoudNanoseconds == 0
                || now &- lastLoudNanoseconds >= Self.silenceNanoseconds)
        if episodeStale {
            resetEpisodeLocked()
        }
        lock.unlock()
    }

    /// Primary detector: Telegram exposes its player controls in the
    /// accessibility tree while a voice message plays (a "Пауза" button
    /// plus a "Позиция воспроизведения" slider). That is an exact fact,
    /// unlike the audio heuristics, so it confirms within one poll and
    /// ends the voice state as soon as the controls disappear. The audio
    /// paths remain as fallback when accessibility is unavailable.
    private func evaluateAccessibilityPlayer(pid: pid_t) {
        guard let playing = TelegramAXDetector.isVoicePlaying(pid: pid) else { return }
        lock.lock()
        if playing {
            axInactivePolls = 0
            axActive = true
            guard !active else { lock.unlock(); return }
            active = true
            pausePilotLog.info("Telegram voice audio confirmed (accessibility player)")
            let callback = onActivity
            lock.unlock()
            DispatchQueue.main.async { callback(true) }
            return
        }
        guard axActive else { lock.unlock(); return }
        axInactivePolls += 1
        guard axInactivePolls >= 2 else { lock.unlock(); return }
        axActive = false
        axInactivePolls = 0
        let wasActive = active
        active = false
        resetEpisodeLocked()
        outputSinceNanoseconds = 0
        lastOutputTrueNanoseconds = 0
        pausePilotLog.info("Telegram audio became quiet (accessibility player)")
        let callback = onActivity
        lock.unlock()
        if wasActive {
            DispatchQueue.main.async { callback(false) }
        }
    }

    private func levelChanged(_ level: Double) {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        if level > episodePeakRMS { episodePeakRMS = level }
        guard level >= threshold else {
            lock.unlock()
            return
        }
        if lastLoudNanoseconds == 0 {
            firstLoudNanoseconds = now
        } else {
            // Count the gap since the previous loud buffer, capped so a
            // long pause inside a voice message does not inflate the total.
            loudAccumulatedNanoseconds &+= min(now &- lastLoudNanoseconds, Self.loudGapCapNanoseconds)
        }
        lastLoudNanoseconds = now
        let outputRecent = lastOutputTrueNanoseconds > 0
            && now &- lastOutputTrueNanoseconds <= 2_000_000_000
        guard !active,
              outputRecent,
              loudAccumulatedNanoseconds >= Self.confirmLoudNanoseconds,
              firstLoudNanoseconds > 0,
              now &- firstLoudNanoseconds >= Self.confirmSpanNanoseconds else {
            lock.unlock()
            return
        }
        active = true
        pausePilotLog.info("Telegram voice audio confirmed (sustained RMS, peak=\(self.episodePeakRMS))")
        let callback = onActivity
        lock.unlock()
        DispatchQueue.main.async { callback(true) }
    }

    /// Must be called with `lock` held.
    private func resetEpisodeLocked() {
        loudAccumulatedNanoseconds = 0
        firstLoudNanoseconds = 0
        lastLoudNanoseconds = 0
        episodePeakRMS = 0
    }

    private func setActive(_ value: Bool) {
        lock.lock()
        let changed = active != value
        active = value
        if !value {
            loudAccumulatedNanoseconds = 0
            firstLoudNanoseconds = 0
            lastLoudNanoseconds = 0
            episodePeakRMS = 0
            outputSinceNanoseconds = 0
            lastOutputTrueNanoseconds = 0
            axActive = false
            axInactivePolls = 0
        }
        lock.unlock()
        if changed {
            let callback = onActivity
            DispatchQueue.main.async { callback(value) }
        }
    }
}

private enum CoreAudioProcess {
    static func objectID(pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var input = pid
        var output = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let result = withUnsafePointer(to: &input) { inputPointer in
            withUnsafeMutablePointer(to: &output) { outputPointer in
                AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                            UInt32(MemoryLayout<pid_t>.size), inputPointer, &size, outputPointer)
            }
        }
        return result == noErr && output != kAudioObjectUnknown ? output : nil
    }

    static func isRunningOutput(pid: pid_t) -> Bool {
        guard let process = objectID(pid: pid) else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = withUnsafeMutablePointer(to: &running) { outputPointer in
            AudioObjectGetPropertyData(process, &address, 0, nil, &size, outputPointer)
        }
        return status == noErr && running != 0
    }
}

private enum TelegramAXDetector {
    private static let pauseDescriptions: Set<String> = ["Пауза", "Pause"]
    private static let positionDescriptions: Set<String> = ["Позиция воспроизведения", "Playback position"]
    nonisolated(unsafe) private static var prompted = false
    nonisolated(unsafe) private static var lastLoggedState = ""

    private static func logTransition(_ state: String) {
        guard state != lastLoggedState else { return }
        lastLoggedState = state
        pausePilotLog.info("AX player state: \(state, privacy: .public)")
    }

    /// Returns true when Telegram's player UI shows an actively playing
    /// item (pause button + position slider), false when the tree was
    /// readable but no such controls exist, and nil when accessibility
    /// is unavailable.
    static func isVoicePlaying(pid: pid_t) -> Bool? {
        guard AXIsProcessTrusted() else {
            if !prompted {
                prompted = true
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            logTransition("untrusted")
            return nil
        }
        let application = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else {
            logTransition("no-windows")
            return nil
        }

        var sawPause = false
        var sawPosition = false
        var visited = 0
        func visit(_ element: AXUIElement, _ depth: Int) {
            guard depth < 45, visited < 5000, !(sawPause && sawPosition) else { return }
            visited += 1
            var descriptionValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descriptionValue) == .success,
               let description = descriptionValue as? String {
                if pauseDescriptions.contains(description) { sawPause = true }
                if positionDescriptions.contains(description) { sawPosition = true }
            }
            var childrenValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
                  let children = childrenValue as? [AXUIElement] else { return }
            for child in children { visit(child, depth + 1) }
        }
        for window in windows {
            visit(window, 0)
            if sawPause && sawPosition { break }
        }
        let playing = sawPause && sawPosition
        logTransition(playing ? "playing" : "idle")
        return playing
    }
}

private enum TelegramProcessLocator {
    private static let knownBundleIDs = [
        "ru.keepcoder.Telegram", "ru.telegram.desktop", "org.telegram.desktop", "com.tdesktop.Telegram"
    ]

    static func find() -> pid_t? {
        for bundleID in knownBundleIDs {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return app.processIdentifier
            }
        }
        return NSWorkspace.shared.runningApplications.first {
            ($0.localizedName ?? "").localizedCaseInsensitiveContains("Telegram")
        }?.processIdentifier
    }

    static func isRunningOutput(pid: pid_t) -> Bool {
        CoreAudioProcess.isRunningOutput(pid: pid)
    }
}

@available(macOS 14.2, *)
private final class TelegramProcessTap {
    private let pid: pid_t
    private let onLevel: (Double) -> Void
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var running = false
    private var isFloat = true
    private var bytesPerSample = MemoryLayout<Float>.size

    init(process: pid_t, onLevel: @escaping (Double) -> Void) {
        self.pid = process
        self.onLevel = onLevel
    }

    func start() -> Bool {
        guard let processObject = CoreAudioProcess.objectID(pid: pid) else {
            pausePilotLog.error("Could not translate Telegram pid to Core Audio process")
            return false
        }
        let description = CATapDescription(monoMixdownOfProcesses: [processObject])
        description.name = "PausePilot Telegram Tap"
        description.isPrivate = true
        description.muteBehavior = CATapMuteBehavior(rawValue: 0)!
        let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
        guard tapStatus == noErr else {
            pausePilotLog.error("AudioHardwareCreateProcessTap failed: \(tapStatus)")
            return false
        }

        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "PausePilot Telegram Monitor",
            kAudioAggregateDeviceUIDKey as String: "com.pausepilot.telegram-monitor.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceIsStackedKey as String: false,
            kAudioAggregateDeviceTapAutoStartKey as String: true,
            kAudioAggregateDeviceTapListKey as String: [[
                kAudioSubTapUIDKey as String: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey as String: true
            ]]
        ]
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregateID)
        guard aggregateStatus == noErr else {
            pausePilotLog.error("AudioHardwareCreateAggregateDevice failed: \(aggregateStatus)")
            cleanup(); return false
        }

        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(aggregateID, &formatAddress, 0, nil, &formatSize, &format) == noErr else {
            pausePilotLog.error("Could not read Telegram tap audio format")
            cleanup(); return false
        }
        isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        bytesPerSample = Int(format.mBitsPerChannel / 8)
        guard bytesPerSample == 2 || bytesPerSample == 4 else { cleanup(); return false }
        guard !isFloat || bytesPerSample == MemoryLayout<Float>.size else { cleanup(); return false }

        var localProc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&localProc, aggregateID, nil) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var sum: Double = 0
            var count = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let samples = Int(buffer.mDataByteSize) / self.bytesPerSample
                if self.isFloat {
                    let values = data.assumingMemoryBound(to: Float.self)
                    for index in 0..<samples {
                        let value = Double(values[index]); sum += value * value
                    }
                } else if self.bytesPerSample == 2 {
                    let values = data.assumingMemoryBound(to: Int16.self)
                    for index in 0..<samples {
                        let value = Double(values[index]) / Double(Int16.max); sum += value * value
                    }
                } else {
                    let values = data.assumingMemoryBound(to: Int32.self)
                    for index in 0..<samples {
                        let value = Double(values[index]) / Double(Int32.max); sum += value * value
                    }
                }
                count += samples
            }
            if count > 0 { self.onLevel(sqrt(sum / Double(count))) }
        }
        guard status == noErr, let localProc else {
            pausePilotLog.error("Audio IO proc creation failed: \(status)")
            cleanup(); return false
        }
        procID = localProc
        let startStatus = AudioDeviceStart(aggregateID, localProc)
        guard startStatus == noErr else {
            pausePilotLog.error("Audio device start failed: \(startStatus)")
            cleanup(); return false
        }
        running = true
        pausePilotLog.info("Telegram audio tap is running")
        return true
    }

    func stop() {
        if running, let procID { AudioDeviceStop(aggregateID, procID) }
        if let procID { AudioDeviceDestroyIOProcID(aggregateID, procID) }
        cleanup()
    }

    private func cleanup() {
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID); aggregateID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID); tapID = kAudioObjectUnknown
        }
        procID = nil; running = false
    }
}
