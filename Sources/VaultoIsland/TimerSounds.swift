import AppKit
import AVFoundation

// Звуки таймеров: сигнал окончания и предупреждение (системные звуки macOS) и фоновый звук.
// Фон генерируется на лету (шумы, тиканье часов) — без файлов и без микрофона.

enum FocusNoise: String, CaseIterable, Identifiable {
    case off, tick, tickBrown, white, pink, brown
    var id: String { rawValue }

    @MainActor var name: String {
        switch self {
        case .off: return L("Нет", "Off")
        case .tick: return L("Тиканье часов", "Clock ticking")
        case .tickBrown: return L("Тиканье и дождь", "Ticking and rain")
        case .white: return L("Белый шум", "White noise")
        case .pink: return L("Розовый шум (мягче)", "Pink noise (softer)")
        case .brown: return L("Коричневый шум (как дождь)", "Brown noise (like rain)")
        }
    }

    /// Код для генератора на аудиопотоке.
    var code: Int {
        switch self {
        case .off: return 0
        case .white: return 1
        case .pink: return 2
        case .brown: return 3
        case .tick: return 4
        case .tickBrown: return 5
        }
    }
}

/// Когда играет фоновый звук.
enum NoiseScope: String, CaseIterable, Identifiable {
    case focus, anyTimer
    var id: String { rawValue }
}

@MainActor
final class TimerSounds {
    static let shared = TimerSounds()
    static let silent = "none"
    /// Мягкий звук предупреждения «скоро конец» — отличается от сигнала окончания.
    static let warningSound = "Tink"

    /// Системные звуки: Glass, Hero, Ping…
    static let systemSounds: [String] = {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
        let found = names.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sorted()
        return found.isEmpty ? ["Glass", "Hero", "Ping", "Purr", "Submarine"] : found
    }()

    private var ringTask: Task<Void, Never>?
    private var current: NSSound?
    private(set) var isRinging = false

    // MARK: Signal

    func play(_ name: String? = nil) {
        let name = name ?? AppSettings.shared.timerSound
        // Снимки для README собираются в фоне — без звука.
        guard ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT"] == nil, name != Self.silent, let base = NSSound(named: NSSound.Name(name)),
              let sound = base.copy() as? NSSound else { return }
        sound.volume = Float(AppSettings.shared.timerVolume)
        sound.play()
        current = sound
    }

    /// Сигнал окончания. С повтором — каждые 3 с, пока не наведут на остров или не нажмут кнопку (до ~30 с).
    func ring(repeating: Bool) {
        stopRinging()
        play()
        guard repeating, AppSettings.shared.timerSound != Self.silent else { return }
        isRinging = true
        ringTask = Task { @MainActor [weak self] in
            for _ in 0..<9 {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.play()
            }
            self?.isRinging = false
        }
    }

    func stopRinging() {
        ringTask?.cancel()
        ringTask = nil
        isRinging = false
    }

    func stopAll() {
        stopRinging()
        current?.stop()
        stopNoise()
    }

    // MARK: Noise

    private var engine: AVAudioEngine?
    private let noise = NoiseGenerator()
    /// Прослушивание из настроек — независимо от таймеров.
    private(set) var previewingNoise = false

    func togglePreview() {
        previewingNoise.toggle()
        updateNoise()
    }

    /// Фон играет, пока идёт фокус (или любой таймер — по настройке), и при прослушивании.
    func updateNoise() {
        let kind = AppSettings.shared.focusNoise
        let anyTimer = AppSettings.shared.noiseScope == .anyTimer
        let active = TimerService.shared.timers.contains { timer in
            timer.isRunning && (anyTimer ? !timer.kind.isBreak : timer.kind == .focus)
        }
        guard kind != .off, active || previewingNoise else {
            stopNoise()
            return
        }
        noise.kind = kind.code
        if engine == nil { startEngine() }
        engine?.mainMixerNode.outputVolume = Float(AppSettings.shared.noiseVolume)
    }

    private func startEngine() {
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        noise.sampleRate = rate
        let node = Self.makeSource(noise, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = Float(AppSettings.shared.noiseVolume)
        // Сменилось устройство вывода (наушники, монитор) — движок останавливается сам; поднимаем заново.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                log("focus noise: audio device changed, restarting")
                TimerSounds.shared.stopNoise()
                TimerSounds.shared.updateNoise()
            }
        }
        do {
            try engine.start()
            self.engine = engine
            log("focus noise: on")
        } catch {
            log("focus noise failed: \(error.localizedDescription)")
        }
    }

    private var configObserver: NSObjectProtocol?

    private func stopNoise() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        guard let engine else { return }
        engine.stop()
        self.engine = nil
        log("focus noise: off")
    }

    /// Рендер-блок живёт на аудиопотоке, поэтому создаётся вне главного актора.
    private nonisolated static func makeSource(_ generator: NoiseGenerator, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for frame in 0..<Int(frameCount) {
                let value = generator.next()
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = value
                }
            }
            return noErr
        }
    }
}

/// Генератор шума для аудиопотока. kind меняется с главного потока — гонка безвредна (Int).
final class NoiseGenerator: @unchecked Sendable {
    var kind = 3
    var sampleRate = 48_000.0
    /// Тиканье: номер сэмпла внутри секунды и чётность секунды («тик» и «так» разной высоты).
    private var tickSample = 0
    private var tock = false
    private var seed: UInt32 = 0x9E37_79B9
    private var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0
    private var brown = 0.0

    func next() -> Float {
        seed ^= seed << 13
        seed ^= seed >> 17
        seed ^= seed << 5
        let white = Double(seed) / Double(UInt32.max) * 2 - 1
        switch kind {
        case 4:
            return Float(tick(white))
        case 5:
            brown = (brown + 0.02 * white) / 1.02
            return Float(tick(white) + brown * 1.4)
        case 1:
            return Float(white * 0.25)
        case 2:
            // Paul Kellet's pink noise filter.
            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
            b6 = white * 0.115926
            return Float(pink * 0.06)
        default:
            brown = (brown + 0.02 * white) / 1.02
            return Float(brown * 2.2)
        }
    }

    /// Механические часы: раз в секунду короткий щелчок — затухающий тон с шорохом.
    private func tick(_ white: Double) -> Double {
        let period = max(1, Int(sampleRate))
        tickSample += 1
        if tickSample >= period {
            tickSample = 0
            tock.toggle()
        }
        let t = Double(tickSample) / sampleRate
        guard t < 0.03 else { return 0 }
        let envelope = exp(-t * 260)
        let pitch = tock ? 2_600.0 : 3_300.0
        return envelope * (0.45 * sin(2 * .pi * pitch * t) + 0.35 * white)
    }
}
