import AVFoundation
import Foundation

/// A recording track: AAC in an ADTS `.aac` file. Every AAC frame carries its
/// own header, so a file cut off mid-recording (a crash, `kill -9`) reads back
/// up to its last complete frame; AAC in CAF or M4A stays unreadable until
/// its packet table is written on close (rca-005).
enum AACTrack {
    /// ADTS keeps no record of the encoder delay: a decoded track starts with
    /// this many frames of silence before its first captured sample. Track
    /// start offsets subtract it, so file time 0 sits on the meeting clock.
    static let primingFrames = 2112

    static func create(at url: URL, format: AVAudioFormat) throws -> AVAudioFile {
        try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
        ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }

    /// The wall-clock time of the file's first decoded frame, given the time
    /// of its first captured sample.
    static func fileStart(firstSample: Date, sampleRate: Double) -> Date {
        firstSample.addingTimeInterval(-Double(primingFrames) / sampleRate)
    }
}
