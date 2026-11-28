import AppKit
import SwiftUI

// Диктовка из Vaulto Note в острове.
// Vaulto Note рассылает только состояние (не текст и не звук) через DistributedNotificationCenter,
// протокол — docs/ECOSYSTEM.md. Остров слушает и показывает запись в «крыльях»:
// красная точка и волна слева, таймер справа; потом спиннер расшифровки и галочка.

enum VaultoNote {
    static let bundleID = "com.vaultonote.mac"
    static let releasesURL = URL(string: "https://github.com/dirusanov/vaulto-note-mac/releases/latest")!
    static let stateName = Notification.Name("com.vaulto.dictation.state")
    static let levelName = Notification.Name("com.vaulto.dictation.level")

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static func openOrDownload() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(releasesURL)
        }
    }
}

enum DictationActivity: Equatable {
    case recording(started: Date)
    case transcribing
    case done
}

@MainActor
final class DictationService: ObservableObject {
    static let shared = DictationService()

    @Published private(set) var activity: DictationActivity?
    /// Последние уровни микрофона (0…1), старые слева — для маленькой волны.
    @Published private(set) var levels: [Double] = Array(repeating: 0, count: 5)

    private var observers: [NSObjectProtocol] = []
    private var doneTask: Task<Void, Never>?
    private var staleTimer: Timer?
    private var lastSignal = Date()

    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: VaultoNote.stateName, object: VaultoNote.bundleID, queue: .main) { note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { DictationService.shared.handleState(info) }
        })
        observers.append(center.addObserver(forName: VaultoNote.levelName, object: VaultoNote.bundleID, queue: .main) { note in
            let level = (note.userInfo?["level"] as? Double) ?? 0
            MainActor.assumeIsolated { DictationService.shared.handleLevel(level) }
        })
        // Vaulto Note закрыли или он упал посреди записи — не держим индикатор вечно.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == VaultoNote.bundleID else { return }
            MainActor.assumeIsolated { DictationService.shared.set(nil) }
        })
        staleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                let service = DictationService.shared
                // Состояние без единого сигнала дольше 15 минут — точно потерянное.
                if service.activity != nil, Date().timeIntervalSince(service.lastSignal) > 15 * 60 { service.set(nil) }
            }
        }
    }

    private func handleState(_ info: [AnyHashable: Any]) {
        guard AppSettings.shared.dictationWings else { return }
        lastSignal = Date()
        switch info["phase"] as? String {
        case "recording":
            let started = (info["started"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
            levels = Array(repeating: 0, count: levels.count)
            set(.recording(started: started))
        case "transcribing":
            set(.transcribing)
        case "idle":
            if info["outcome"] as? String == "done", activity != nil {
                set(.done)
                doneTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    guard !Task.isCancelled, self.activity == .done else { return }
                    self.set(nil)
                }
            } else {
                set(nil)
            }
        default:
            break
        }
        log("dictation: \(String(describing: activity))")
    }

    private func handleLevel(_ level: Double) {
        guard case .recording = activity else { return }
        lastSignal = Date()
        levels.removeFirst()
        levels.append(min(1, max(0, level)))
    }

    private func set(_ value: DictationActivity?) {
        doneTask?.cancel()
        doneTask = nil
        activity = value
    }

    /// `ISLAND_DEMO_DICTATION=recording|transcribing|done` — для снимков.
    func loadDemo(_ kind: String) {
        switch kind {
        case "transcribing": activity = .transcribing
        case "done": activity = .done
        default:
            activity = .recording(started: Date().addingTimeInterval(-7))
            levels = [0.35, 0.8, 0.55, 0.95, 0.45]
        }
    }
}

// MARK: - Крылья

enum DictationWing {
    static let width: CGFloat = 50
    static let inset: CGFloat = 8
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)
}

struct DictationLeadingWing: View {
    let activity: DictationActivity
    @ObservedObject private var service = DictationService.shared
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 5) {
            switch activity {
            case .recording:
                Circle()
                    .fill(DictationWing.red)
                    .frame(width: 8, height: 8)
                    .shadow(color: DictationWing.red.opacity(0.8), radius: pulse ? 4 : 1)
                    .opacity(pulse ? 1 : 0.55)
                    .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
                    .onAppear { pulse = true }
                LevelBars(levels: Array(service.levels.suffix(4)), color: .white)
            case .transcribing:
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Island.join)
                    .transition(.scale.combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(width: DictationWing.width - DictationWing.inset, height: 22)
        .padding(.leading, DictationWing.inset)
    }
}

struct DictationTrailingWing: View {
    let activity: DictationActivity

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            switch activity {
            case .recording(let started):
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.elapsed(since: started, at: context.date))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(DictationWing.red)
                        .contentTransition(.numericText())
                }
            case .transcribing:
                Spinner()
            case .done:
                Text(L("Готово", "Done"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Island.join)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: DictationWing.width - DictationWing.inset, height: 22)
        .padding(.trailing, DictationWing.inset)
    }
}

extension View {
    /// «0:07», «1:02:05» — сколько идёт запись.
    static func elapsed(since start: Date, at now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Белая дуга, вращается сама (ProgressView на чёрном почти не виден).
struct Spinner: View {
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.7)
            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

/// Столбики уровня микрофона — реальная громкость, а не декоративная анимация.
struct LevelBars: View {
    let levels: [Double]
    var color: Color = .white
    var height: CGFloat = 12

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(0.9))
                    .frame(width: 2.5, height: max(3, height * levels[index]))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.1), value: levels)
    }
}

// MARK: - Баннер в раскрытом острове

struct DictationBanner: View {
    let activity: DictationActivity
    @ObservedObject private var service = DictationService.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            if case .recording(let started) = activity {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Self.elapsed(since: started, at: context.date))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Island.secondary)
                }
            }
            Spacer(minLength: 6)
            switch activity {
            case .recording: LevelBars(levels: service.levels, color: DictationWing.red, height: 14)
            case .transcribing: Spinner()
            case .done: EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Island.card(tint))
    }

    private var icon: String {
        switch activity {
        case .recording: return "mic.fill"
        case .transcribing: return "waveform"
        case .done: return "checkmark.circle.fill"
        }
    }

    private var title: String {
        switch activity {
        case .recording: return L("Запись", "Recording")
        case .transcribing: return L("Расшифровка…", "Transcribing…")
        case .done: return L("Готово", "Done")
        }
    }

    private var tint: Color {
        switch activity {
        case .recording: return DictationWing.red
        case .transcribing: return .white
        case .done: return Island.join
        }
    }
}
