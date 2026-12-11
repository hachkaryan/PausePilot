import SwiftUI
import ServiceManagement

@available(macOS 14.2, *)
@main
struct PausePilotApp: App {
    @StateObject private var model = PausePilotModel()

    var body: some Scene {
        MenuBarExtra {
            PausePilotPopover(model: model)
        } label: {
            Image(systemName: model.isMonitoring ? "waveform" : "waveform.slash")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
                .frame(width: 560, height: 500)
        }
    }
}

@MainActor
@available(macOS 14.2, *)
final class PausePilotModel: ObservableObject {
    @Published var isMonitoring: Bool {
        didSet { UserDefaults.standard.set(isMonitoring, forKey: "isMonitoring") }
    }
    @Published var isPausedForVoice = false
    @Published var pausedMusicLabel: String?
    @Published var telegramDetected = false
    @Published var manualTestResult: String?
    @Published var manualTestSucceeded = false
    @Published var sensitivity: Double {
        didSet { UserDefaults.standard.set(sensitivity, forKey: "sensitivity") }
    }
    @Published var launchAtLogin = false {
        didSet {
            UserDefaults.standard.set(launchAtLogin, forKey: "launchAtLogin")
            guard isInitializing == false else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                loginItemError = nil
            } catch {
                loginItemError = error.localizedDescription
            }
        }
    }
    @Published var loginItemError: String?

    private var monitor: TelegramAudioMonitor?
    private let media = MediaController()
    private var isInitializing = true

    init() {
        isMonitoring = UserDefaults.standard.object(forKey: "isMonitoring") as? Bool ?? true
        let storedSensitivity: Double?
        if let number = UserDefaults.standard.object(forKey: "sensitivity") as? NSNumber {
            storedSensitivity = number.doubleValue
        } else if let string = UserDefaults.standard.object(forKey: "sensitivity") as? String {
            storedSensitivity = Double(string)
        } else {
            storedSensitivity = nil
        }
        // Older builds used a 5...60% RMS scale that could never trigger on
        // real speech (measured tap RMS is roughly 0.015...0.045). Migrate
        // any out-of-range stored value back to a working default.
        sensitivity = storedSensitivity.flatMap { (0.005...0.03).contains($0) ? $0 : nil } ?? 0.012
        launchAtLogin = UserDefaults.standard.bool(forKey: "launchAtLogin")
        isInitializing = false
        if isMonitoring { installMonitor() }
    }

    func toggleMonitoring() {
        isMonitoring.toggle()
        if isMonitoring {
            installMonitor()
        } else {
            removeMonitor()
            if isPausedForVoice {
                _ = media.resumeIfNeeded()
            }
            isPausedForVoice = false
            pausedMusicLabel = nil
            telegramDetected = false
        }
    }

    func testPauseCommand() {
        let result = media.pauseForTesting()
        if result.playing.isEmpty {
            manualTestSucceeded = false
            if result.unknown.contains(.spotify) {
                manualTestResult = "Spotify не отвечает. Разреши PausePilot управлять Spotify в системном запросе и попробуй снова."
            } else {
                manualTestResult = "Музыка сейчас не играет. Запусти Яндекс Музыку или Spotify и попробуй снова."
            }
        } else if result.paused.isEmpty {
            manualTestSucceeded = false
            let names = result.playing.map(\.displayName).joined(separator: ", ")
            manualTestResult = "Не удалось поставить на паузу: \(names). Проверь разрешения Accessibility и Automation."
        } else {
            manualTestSucceeded = true
            let names = result.paused.map(\.displayName).joined(separator: ", ")
            manualTestResult = "Команда паузы отправлена: \(names)."
        }
    }

    private func installMonitor() {
        monitor = TelegramAudioMonitor(threshold: sensitivity) { [weak self] active in
            Task { @MainActor in self?.voiceActivityChanged(active) }
        }
        monitor?.start()
    }

    private func removeMonitor() {
        monitor?.stop()
        monitor = nil
    }

    private func voiceActivityChanged(_ active: Bool) {
        telegramDetected = active
        if active && !isPausedForVoice {
            let paused = media.pauseIfPlaying()
            isPausedForVoice = !paused.isEmpty
            pausedMusicLabel = paused.map(\.displayName).joined(separator: " + ")
        } else if !active && isPausedForVoice {
            if media.resumeIfNeeded() {
                isPausedForVoice = false
                pausedMusicLabel = nil
            }
        }
    }
}
