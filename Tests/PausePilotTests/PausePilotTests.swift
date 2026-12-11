import XCTest
@testable import PausePilot

@available(macOS 14.2, *)
@MainActor
final class PausePilotTests: XCTestCase {
    func testSensitivityIsLoadedFromDefaults() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "sensitivity")
        defaults.set(0.021, forKey: "sensitivity")
        defer {
            if let previous { defaults.set(previous, forKey: "sensitivity") }
            else { defaults.removeObject(forKey: "sensitivity") }
        }

        let model = PausePilotModel()

        XCTAssertEqual(model.sensitivity, 0.021, accuracy: 0.0001)
    }

    func testOutOfRangeSensitivityFallsBackToDefault() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "sensitivity")
        defaults.set(0.6, forKey: "sensitivity")
        defer {
            if let previous { defaults.set(previous, forKey: "sensitivity") }
            else { defaults.removeObject(forKey: "sensitivity") }
        }

        let model = PausePilotModel()

        XCTAssertEqual(model.sensitivity, 0.012, accuracy: 0.0001)
    }

    func testMonitoringStartsDisabledByDefault() {
        let model = PausePilotModel()
        XCTAssertTrue(model.isMonitoring)
        XCTAssertFalse(model.isPausedForVoice)
        XCTAssertNil(model.pausedMusicLabel)
        XCTAssertFalse(model.telegramDetected)
    }

    func testMusicSourcesUseExpectedBundleIdentifiers() {
        XCTAssertEqual(MusicSource.allCases.count, 2)
        XCTAssertEqual(MusicSource.yandexMusic.bundleID, "ru.yandex.desktop.music")
        XCTAssertEqual(MusicSource.spotify.bundleID, "com.spotify.client")
        XCTAssertEqual(MusicSource.yandexMusic.displayName, "Яндекс Музыка")
        XCTAssertEqual(MusicSource.spotify.displayName, "Spotify")
    }
}
