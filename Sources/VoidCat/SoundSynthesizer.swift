import AVFoundation
import Foundation

@MainActor
final class SoundSynthesizer {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private let sampleRate: Double = 44100

    init() {
        setupEngine()
    }

    private func setupEngine() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        if let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        self.engine = engine
        self.player = player
    }

    func playSwallow() {
        playTone(duration: 0.16, startFreq: 210, midFreq: 560, endFreq: 165, amplitude: 0.22)
    }

    func playSpit() {
        playTone(duration: 0.09, startFreq: 310, midFreq: 520, endFreq: 660, amplitude: 0.16)
    }

    private func playTone(duration: Double, startFreq: Double, midFreq: Double, endFreq: Double, amplitude: Float) {
        guard let engine, let player,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return
        }

        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount

        var phase: Double = 0
        for i in 0..<Int(frameCount) {
            let t = Double(i) / Double(frameCount)
            let freq: Double
            if t < 0.45 {
                let p = t / 0.45
                freq = startFreq + (midFreq - startFreq) * p
            } else {
                let p = (t - 0.45) / 0.55
                freq = midFreq + (endFreq - midFreq) * p
            }
            phase += 2.0 * Double.pi * freq / sampleRate
            // Smooth Hann window envelope to avoid clicks
            let envelope = Float(0.5 * (1.0 - cos(2.0 * Double.pi * t)))
            let sample = Float(sin(phase)) * envelope * amplitude
            channelData[i] = sample
        }

        do {
            if !engine.isRunning {
                try engine.start()
            }
            player.scheduleBuffer(buffer, at: nil, options: [])
            if !player.isPlaying {
                player.play()
            }
        } catch {
            // Silently ignore audio errors on headless or restricted audio devices
        }
    }
}
