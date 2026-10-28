// Tracking's sessions: whatever a reading or the camera was waiting for when it was stopped,
// or when another was started, writes nothing afterwards. Run in the app on a simulator.

import Foundation
import Testing
@testable import Traffbild

@MainActor
@Suite("Tracking", .serialized)
struct TrackingTests {
    private final class Marker {}

    /// The app's own copy of 4 s of a recorded card, as a picked recording is copied.
    private func clip() throws -> URL {
        let source = try #require(Bundle(for: Marker.self).url(forResource: "clip", withExtension: "mp4"))
        let copy = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    /// Waits until `condition` holds, for `seconds` at most.
    private func wait(_ seconds: Double, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("a reading stopped while a frame is being read stays stopped")
    func stopWhileReading() async throws {
        let tracking = Tracking()
        tracking.read(try clip(), caliber: 9)
        try await wait(60) {
            guard case .reading(let progress) = tracking.state else { return false }
            return progress > 0
        }
        tracking.stop()
        try await Task.sleep(for: .seconds(2))
        #expect(tracking.state == .idle)
    }

    @Test("a reading stopped before the recording's length is known is left without one")
    func stopBeforeLength() async throws {
        let tracking = Tracking()
        tracking.read(try clip(), caliber: 9)
        tracking.stop()
        try await Task.sleep(for: .seconds(2))
        #expect(tracking.duration == nil)
        #expect(tracking.state == .idle)
    }

    @Test("the camera shows as starting from the tap, and stopping it then leaves nothing to come back")
    func stopWhileStarting() async throws {
        let tracking = Tracking()
        // The permission prompt may stay up in a test run: the watching is never waited for.
        let watching = Task { await tracking.watch(caliber: 5.6) }
        defer { watching.cancel() }
        try await wait(5) { tracking.state == .starting }
        #expect(tracking.state == .starting)
        #expect(tracking.isActive)
        tracking.stop()
        #expect(tracking.state == .idle)
        try await Task.sleep(for: .seconds(2))
        #expect(tracking.state == .idle)
    }
}
