import AVFoundation
import Foundation

@MainActor
final class SoundSynthesizer {
    static let shared = SoundSynthesizer()

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private let sampleRate: Double = 44100
    private lazy var monoFormat: AVAudioFormat? = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)
    private var idlePauseWork: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?

    /// Automatically pause AVAudioEngine after this many seconds of silence so macOS releases the audio channel.
    private static let idlePauseDelay: TimeInterval = 2.5

    init() {
        setupEngine()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in
                guard let self, let engine = self.engine else { return }
                if let obj = note.object as AnyObject?, obj !== engine { return }
                self.rebuildEngine()
            }
        }
    }

    private func setupEngine() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        if let format = monoFormat {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        self.engine = engine
        self.player = player
    }

    private func rebuildEngine() {
        idlePauseWork?.cancel()
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        setupEngine()
    }

    func playSwallow() {
        playTone(duration: 0.16, startFreq: 210, midFreq: 560, endFreq: 165, amplitude: 0.22)
    }

    func playSpit() {
        playTone(duration: 0.09, startFreq: 310, midFreq: 520, endFreq: 660, amplitude: 0.16)
    }

    /// Playful soft double-bubble pop when full at 6 items.
    func playBurp() {
        playSynthesized(duration: 0.30, amplitude: 0.15) { t, _ in
            if t < 0.11 {
                let u = t / 0.11
                let f = 185.0 + 190.0 * u * u
                let env = sin(u * .pi)
                return (f, env)
            } else if t > 0.15 && t < 0.28 {
                let u = (t - 0.15) / 0.13
                let f = 250.0 + 240.0 * u * u
                let env = sin(u * .pi) * 0.88
                return (f, env)
            }
            return (220.0, 0.0)
        }
    }

    /// Light cartoon warbling chime when shaken dizzy.
    func playDizzy() {
        playSynthesized(duration: 0.32, amplitude: 0.11) { t, duration in
            let u = t / duration
            let f = 510.0 + sin(t * 2.0 * .pi * 14.0) * 68.0 - 95.0 * u
            let env = sin(u * .pi)
            return (f, env)
        }
    }

    /// Gentle comical descending slide whistle when dropped in mid-air.
    func playFall() {
        playSynthesized(duration: 0.24, amplitude: 0.11) { t, duration in
            let u = t / duration
            let f = 620.0 * pow(0.38, u)
            let env = sin(u * .pi)
            return (f, env)
        }
    }

    /// Subtle, warm low velvet cat purr rumble when petted into a smile.
    func playPurr() {
        guard let engine, let player, let format = monoFormat else {
            return
        }
        let duration = 0.36
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channelData = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        var phase1 = 0.0
        var phase2 = 0.0
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let u = t / duration
            phase1 += 2.0 * .pi * 62.0 / sampleRate
            phase2 += 2.0 * .pi * 124.0 / sampleRate
            let flutter = 0.55 + 0.45 * sin(2.0 * .pi * 25.0 * t)
            let env = 0.5 * (1.0 - cos(2.0 * .pi * u))
            let wave = (sin(phase1) * 0.65 + sin(phase2) * 0.35) * flutter
            channelData[i] = Float(wave * env * 0.10)
        }
        schedule(buffer: buffer, duration: duration, engine: engine, player: player)
    }

    /// Satisfied soft two-note digest chime on Clear All.
    func playDigest() {
        playSynthesized(duration: 0.20, amplitude: 0.13) { t, duration in
            let u = t / duration
            let f = u < 0.45 ? 490.0 : 370.0
            let localU = u < 0.45 ? (u / 0.45) : ((u - 0.45) / 0.55)
            let env = sin(localU * .pi) * (u < 0.45 ? 0.9 : 1.0)
            return (f, env)
        }
    }

    private func playTone(duration: Double, startFreq: Double, midFreq: Double, endFreq: Double, amplitude: Float) {
        playSynthesized(duration: duration, amplitude: amplitude) { t, dur in
            let u = t / dur
            let freq: Double
            if u < 0.45 {
                let p = u / 0.45
                freq = startFreq + (midFreq - startFreq) * p
            } else {
                let p = (u - 0.45) / 0.55
                freq = midFreq + (endFreq - midFreq) * p
            }
            let env = 0.5 * (1.0 - cos(2.0 * .pi * u))
            return (freq, env)
        }
    }

    private func playSynthesized(
        duration: Double,
        amplitude: Float,
        generator: (Double, Double) -> (freq: Double, env: Double)
    ) {
        guard let engine, let player, let format = monoFormat else {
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
            let t = Double(i) / sampleRate
            let (freq, env) = generator(t, duration)
            phase += 2.0 * Double.pi * freq / sampleRate
            channelData[i] = Float(sin(phase) * env) * amplitude
        }

        schedule(buffer: buffer, duration: duration, engine: engine, player: player)
    }

    private func schedule(
        buffer: AVAudioPCMBuffer,
        duration: Double,
        engine: AVAudioEngine,
        player: AVAudioPlayerNode
    ) {
        idlePauseWork?.cancel()
        do {
            if !engine.isRunning {
                try engine.start()
            }
            player.scheduleBuffer(buffer, at: nil, options: [])
            if !player.isPlaying {
                player.play()
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let engine = self.engine, let player = self.player else { return }
                player.stop()
                if engine.isRunning {
                    engine.pause()
                }
            }
            idlePauseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + Self.idlePauseDelay, execute: work)
        } catch {
            // Silently ignore audio errors on headless or restricted audio devices
        }
    }
}
