import Accelerate
import AVFoundation
import Foundation

/// Which seconds of a recording carried sound on either track, for the
/// long-silence safety net. Only buffer levels are measured; no audio is kept.
final class SoundActivity: @unchecked Sendable {
    /// A buffer at or above this RMS (-45 dBFS) is sound: speech or call audio,
    /// not a quiet room's noise floor.
    static let threshold: Float = 0.0056

    private let lock = NSLock()
    private var seconds: Set<Int> = []

    /// Called from audio callbacks. `uptime` is `ProcessInfo.systemUptime`.
    func observe(_ buffer: AVAudioPCMBuffer, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard Self.isSound(buffer) else { return }
        mark(at: uptime)
    }

    func mark(at uptime: TimeInterval) {
        let second = Int(uptime)
        lock.withLock {
            seconds.insert(second)
            if seconds.count > 2000 { seconds = seconds.filter { $0 > second - 1800 } }
        }
    }

    /// Distinct seconds with sound at or after `uptime`.
    func audibleSeconds(since uptime: TimeInterval) -> Int {
        let first = Int(uptime.rounded(.up))
        return lock.withLock { seconds.filter { $0 >= first }.count }
    }

    /// Unreadable formats count as sound, so they can never end a recording.
    static func isSound(_ buffer: AVAudioPCMBuffer) -> Bool {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard frames > 0 else { return false }
        guard let data = buffer.floatChannelData else { return true }
        // Interleaved float buffers keep every channel behind the first pointer.
        let blocks = buffer.format.isInterleaved ? [(data[0], frames * channels)] : (0..<channels).map { (data[$0], frames) }
        var total: Float = 0
        for (pointer, count) in blocks {
            var meanSquare: Float = 0
            vDSP_measqv(pointer, 1, &meanSquare, vDSP_Length(count))
            total += meanSquare * Float(count)
        }
        return (total / Float(frames * channels)).squareRoot() >= threshold
    }
}
