import AVFoundation
import Darwin
import Foundation

final class MusicPlayer {
    static let shared = MusicPlayer()

    private let defaultsKey = "musicVolume"
    private let sampleRate: Double = 44_100
    private let engine = AVAudioEngine()
    private let synthPlayer = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var loopBuffer: AVAudioPCMBuffer?
    private var playlist: [URL] = []
    private var playlistIndex = -1
    private var audioPlayer: AVAudioPlayer?
    private(set) var volume: Float
    private(set) var hasPlaylist = false
    private(set) var currentTrackName = "Procedurale"

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        if let stored = UserDefaults.standard.object(forKey: defaultsKey) as? Double {
            volume = Float(stored)
        } else {
            volume = 0.36
        }
        engine.attach(synthPlayer)
        engine.connect(synthPlayer, to: engine.mainMixerNode, format: format)
        synthPlayer.volume = volume
        scanMusicDirectory()
        hasPlaylist = !playlist.isEmpty
        if playlist.isEmpty {
            loopBuffer = makeLoopBuffer()
        }
    }

    func skipToNext() {
        guard hasPlaylist, playlistIndex >= 0 else { return }
        playlistIndex = (playlistIndex + 1) % playlist.count
        playCurrentTrack()
    }

    func skipToPrevious() {
        guard hasPlaylist, playlistIndex >= 0 else { return }
        playlistIndex = (playlistIndex - 2 + playlist.count) % playlist.count
        if playlistIndex < 0 { playlistIndex += playlist.count }
        playCurrentTrack()
    }

    func start() {
        if hasPlaylist {
            playlistIndex = 0
            playCurrentTrack()
        } else if let loopBuffer {
            startSynth(loopBuffer)
        }
    }

    func setVolume(_ newVolume: Float) {
        volume = Swift.max(0, Swift.min(1, newVolume))
        audioPlayer?.volume = volume
        synthPlayer.volume = volume
        UserDefaults.standard.set(Double(volume), forKey: defaultsKey)
    }

    private func playCurrentTrack() {
        guard playlist.indices.contains(playlistIndex) else { return }
        let url = playlist[playlistIndex]
        currentTrackName = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
        audioPlayer?.stop()
        audioPlayer = try? AVAudioPlayer(contentsOf: url)
        audioPlayer?.volume = volume
        audioPlayer?.numberOfLoops = 0
        audioPlayer?.delegate = MusicPlayerDelegate.shared
        audioPlayer?.play()
    }

    private func scanMusicDirectory() {
        let candidateURLs: [URL?] = [
            GameAssets.bundle.resourceURL,
            GameAssets.bundle.url(forResource: "Music", withExtension: nil, subdirectory: "Assets/External"),
            GameAssets.bundle.resourceURL?.appendingPathComponent("Assets/External/Music"),
            URL(fileURLWithPath: "Sources/MiniRTS/Assets/External/Music")
        ]
        for candidate in candidateURLs {
            guard let url = candidate,
                  let contents = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { continue }
            let files = contents.filter { ["ogg", "mp3", "wav", "aac", "m4a"].contains($0.pathExtension.lowercased()) }
            if !files.isEmpty {
                playlist = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
                MusicPlayerDelegate.shared.player = self
                return
            }
        }
    }

    fileprivate func onTrackFinished() {
        guard hasPlaylist else { return }
        playlistIndex = (playlistIndex + 1) % playlist.count
        playCurrentTrack()
    }

    private func startSynth(_ buffer: AVAudioPCMBuffer) {
        do {
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            if !synthPlayer.isPlaying {
                synthPlayer.scheduleBuffer(buffer, at: nil, options: .loops)
                synthPlayer.play()
            }
        } catch {
            print("Music disabled: \(error)")
        }
    }

    private func makeLoopBuffer() -> AVAudioPCMBuffer? {
        let bpm: Double = 74
        let beat = 60 / bpm
        let totalBeats = 32.0
        let frameCount = Int(totalBeats * beat * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let left = channels[0]
        let right = channels[1]

        addDrone(left: left, right: right, frames: frameCount)
        addMelody(left: left, right: right, bpm: bpm)
        addBassPulse(left: left, right: right, bpm: bpm)
        addFrameDrum(left: left, right: right, bpm: bpm, frames: frameCount)
        soften(left: left, right: right, frames: frameCount)
        return buffer
    }

    private func addDrone(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let root = 146.83
        for frame in 0..<frames {
            let t = Double(frame) / sampleRate
            let breath = 0.74 + 0.26 * sin(2 * .pi * 0.07 * t)
            let low = sin(2 * .pi * root * 0.5 * t) * 0.045
            let fifth = sin(2 * .pi * root * 0.75 * t + 0.4) * 0.026
            let octave = sin(2 * .pi * root * t + 0.9) * 0.018
            let sample = Float((low + fifth + octave) * breath)
            left[frame] += sample * 0.95
            right[frame] += sample * 1.05
        }
    }

    private func addMelody(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, bpm: Double) {
        let notes: [(beat: Double, semitone: Int, length: Double, gain: Float, pan: Float)] = [
            (0, 0, 1.4, 0.16, -0.28), (1.5, 1, 0.8, 0.11, 0.24), (2.5, 5, 1.0, 0.13, -0.12),
            (4, 7, 1.5, 0.15, 0.22), (5.5, 5, 0.8, 0.10, -0.18), (6.5, 4, 1.0, 0.12, 0.18),
            (8, 0, 1.0, 0.14, -0.20), (9, 4, 1.0, 0.12, 0.25), (10, 5, 1.0, 0.13, -0.25),
            (11.5, 8, 0.8, 0.12, 0.15), (12.5, 7, 1.0, 0.15, -0.10), (14, 5, 1.5, 0.12, 0.18),
            (16, 0, 1.2, 0.15, -0.22), (17.25, -2, 0.8, 0.10, 0.20), (18.25, 1, 1.0, 0.13, -0.16),
            (20, 5, 1.2, 0.15, 0.25), (21.5, 7, 0.8, 0.12, -0.18), (22.5, 10, 1.0, 0.13, 0.15),
            (24, 8, 1.1, 0.15, -0.24), (25.5, 7, 0.7, 0.10, 0.18), (26.5, 5, 1.0, 0.13, -0.15),
            (28, 4, 1.2, 0.14, 0.22), (29.5, 1, 0.8, 0.11, -0.18), (30.5, 0, 1.3, 0.16, 0.12)
        ]
        for note in notes {
            addPluckedString(left: left, right: right, frequency: frequency(semitone: note.semitone + 12),
                             startBeat: note.beat, beats: note.length, gain: note.gain, pan: note.pan, bpm: bpm)
        }
        for beat in stride(from: 0.0, to: 32.0, by: 8.0) {
            addAulosTone(left: left, right: right, frequency: frequency(semitone: beat == 16 ? 5 : 0),
                         startBeat: beat, beats: 7.5, gain: 0.045, bpm: bpm)
        }
    }

    private func addBassPulse(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, bpm: Double) {
        let pattern: [(Double, Int)] = [(0, -12), (4, -5), (8, -12), (12, -7), (16, -12), (20, -5), (24, -4), (28, -12)]
        for note in pattern {
            addPluckedString(left: left, right: right, frequency: frequency(semitone: note.1),
                             startBeat: note.0, beats: 3.4, gain: 0.11, pan: 0, bpm: bpm)
        }
    }

    private func addPluckedString(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                                   frequency: Double, startBeat: Double, beats: Double, gain: Float, pan: Float, bpm: Double) {
        let beat = 60 / bpm
        let start = Int(startBeat * beat * sampleRate)
        let frames = Int((beats * beat + 1.2) * sampleRate)
        let leftGain = gain * (pan <= 0 ? 1 : 1 - pan * 0.45)
        let rightGain = gain * (pan >= 0 ? 1 : 1 + pan * 0.45)
        let maxFrame = min(start + frames, Int(32 * beat * sampleRate))
        guard start < maxFrame else { return }
        for frame in start..<maxFrame {
            let t = Double(frame - start) / sampleRate
            let envelope = min(1, t * 80) * exp(-3.6 * t)
            let wobble = 1 + 0.002 * sin(2 * .pi * 3.1 * t)
            let phase = 2 * .pi * frequency * wobble * t
            let tone = sin(phase) + 0.35 * sin(phase * 2.01) + 0.15 * sin(phase * 3.02)
            let sample = Float(tone * envelope)
            left[frame] += sample * leftGain
            right[frame] += sample * rightGain
        }
    }

    private func addAulosTone(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                               frequency: Double, startBeat: Double, beats: Double, gain: Float, bpm: Double) {
        let beat = 60 / bpm
        let start = Int(startBeat * beat * sampleRate)
        let frames = Int(beats * beat * sampleRate)
        let maxFrame = min(start + frames, Int(32 * beat * sampleRate))
        guard start < maxFrame else { return }
        for frame in start..<maxFrame {
            let t = Double(frame - start) / sampleRate
            let duration = Double(maxFrame - start) / sampleRate
            let attack = min(1, t / 0.28)
            let release = min(1, max(0, duration - t) / 0.55)
            let envelope = attack * release * (0.74 + 0.26 * sin(2 * .pi * 0.35 * t))
            let vibrato = 1 + 0.006 * sin(2 * .pi * 5.2 * t)
            let phase = 2 * .pi * frequency * vibrato * t
            let tone = sin(phase) + 0.28 * sin(phase * 2) + 0.08 * sin(phase * 3)
            let sample = Float(tone * envelope) * gain
            left[frame] += sample * 0.92
            right[frame] += sample * 1.08
        }
    }

    private func addFrameDrum(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, bpm: Double, frames: Int) {
        let beat = 60 / bpm
        for beatIndex in 0..<32 {
            let start = Int(Double(beatIndex) * beat * sampleRate)
            let length = Int(0.18 * sampleRate)
            let accent: Float = beatIndex.isMultiple(of: 4) ? 0.075 : 0.035
            for offset in 0..<length where start + offset < frames {
                let t = Double(offset) / sampleRate
                let envelope = exp(-28 * t)
                let body = sin(2 * .pi * 92 * t) + 0.35 * sin(2 * .pi * 138 * t)
                let tap = Float(body * envelope) * accent
                left[start + offset] += tap
                right[start + offset] += tap * 0.94
            }
        }
    }

    private func soften(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        for frame in 0..<frames {
            left[frame] = tanhf(left[frame] * 0.9)
            right[frame] = tanhf(right[frame] * 0.9)
        }
    }

    private func frequency(semitone: Int) -> Double {
        146.83 * pow(2, Double(semitone) / 12)
    }
}

private final class MusicPlayerDelegate: NSObject, AVAudioPlayerDelegate {
    static let shared = MusicPlayerDelegate()
    weak var player: MusicPlayer?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        self.player?.onTrackFinished()
    }
}
