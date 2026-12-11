import XCTest
@testable import PausePilot

@available(macOS 14.2, *)
@MainActor
final class SpotifyLiveTests: XCTestCase {
    func testSpotifyPauseAndResumeRoundTrip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PAUSEPILOT_LIVE_TEST"] == "1")
        guard MusicSource.spotify.isRunning else { throw XCTSkip("Spotify is not running") }
        guard MusicSource.spotify.playbackState == .playing else { throw XCTSkip("Spotify is not playing") }

        let media = MediaController()
        let paused = media.pauseIfPlaying()
        defer { _ = media.resumeIfNeeded() }

        XCTAssertEqual(paused, [.spotify])
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(MusicSource.spotify.playbackState, .notPlaying)
        XCTAssertTrue(media.resumeIfNeeded())
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(MusicSource.spotify.playbackState, .playing)
    }
}
