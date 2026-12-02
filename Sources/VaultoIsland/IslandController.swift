import AppKit
import Combine
import SwiftUI

@MainActor
final class IslandController {
    private let window: IslandWindowController
    private var reminderTask: Task<Void, Never>?
    private var reminderWatch: AnyCancellable?
    private var liveSnapshotTimer: Timer?
    private var holdOpen = false

    private var state: IslandState { window.state }

    init() {
        window = IslandWindowController()
        reminderWatch = ReminderCenter.shared.$pending
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] pending in
                if pending == nil { self?.reminderDismissed() }
            }
    }

    // MARK: - Lifecycle

    func start() {
        SystemStats.shared.start()
        let env = ProcessInfo.processInfo.environment
        if let demo = env["ISLAND_DEMO_DICTATION"] {
            DictationService.shared.loadDemo(demo)
        } else {
            DictationService.shared.start()
        }
        if env["ISLAND_DEMO"] != nil {
            CalendarService.shared.loadDemo()
        } else {
            CalendarService.shared.start()
        }
        if env["ISLAND_DEMO_MUSIC"] != nil {
            MediaService.shared.loadDemo()
        } else if env["ISLAND_DEMO"] == nil {
            MediaService.shared.start()
        }

        CalendarService.shared.onReminder = { [weak self] event, lead in
            self?.presentReminder(event: event, lead: lead)
        }
        window.onMeetingStarted = { [weak self] event in
            self?.presentMeetingStart(event)
        }
        TimerService.shared.onFinish = { [weak self] alert in
            self?.window.timerFinished(alert)
        }
        TimerService.shared.start()
        // Отладка: ISLAND_DEBUG_MEDIA=1 — кнопки плеера можно «нажать» извне
        // (distributed notification com.vaulto.island.debug, userInfo cmd = toggle | next | prev).
        if ProcessInfo.processInfo.environment["ISLAND_DEBUG_MEDIA"] != nil {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.vaulto.island.debug"), object: nil, queue: .main
            ) { note in
                let cmd = note.userInfo?["cmd"] as? String ?? ""
                MainActor.assumeIsolated {
                    let media = MediaService.shared
                    log("DEBUG press \(cmd): card «\(media.nowPlaying?.title ?? "—")» playing=\(media.nowPlaying?.playing ?? false) source=\(media.source)")
                    switch cmd {
                    case "toggle": media.togglePlayPause()
                    case "next": media.nextTrack()
                    case "prev": media.previousTrack()
                    default: break
                    }
                }
            }
        }

        holdOpen = ProcessInfo.processInfo.environment["ISLAND_HOLD_OPEN"] != nil
        guard let screen = IslandWindowController.preferredScreen() else { return }
        window.show(on: screen)
    }

    func stop() {
        liveSnapshotTimer?.invalidate()
        reminderTask?.cancel()
        TimerService.shared.stop()
        MediaService.shared.stop()
        window.stop()
    }

    // MARK: - Reminder presentation

    /// Напоминание не держит остров открытым: по умолчанию только «подпрыгивает» отсчёт у выреза,
    /// по выбору — остров показывается на пару секунд и сам сворачивается.
    func presentReminder(event: AgendaEvent, lead: Int) {
        ReminderCenter.shared.pending = MeetingReminder(
            id: "\(event.id)@\(lead)", event: event, lead: lead
        )
        if AppSettings.shared.reminderSound != TimerSounds.silent {
            TimerSounds.shared.play(AppSettings.shared.reminderSound)
        }
        switch AppSettings.shared.reminderStyle {
        case .bump:
            window.nudge()
        case .peek:
            window.peek(seconds: 2.5)
        }
        // Баннер в раскрытом острове живёт 30 с — если навести, видно, о чём напомнили.
        reminderTask?.cancel()
        reminderTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            if ReminderCenter.shared.pending != nil { ReminderCenter.shared.dismiss() }
        }
    }

    /// Встреча началась: зелёный баннер «Встреча началась» с названием и «Войти»,
    /// остров раскрывается на несколько секунд (по настройке), наведение оставляет его открытым.
    func presentMeetingStart(_ event: AgendaEvent) {
        let settings = AppSettings.shared
        // Человек диктует — не отвлекаем раскрытием, хватит подпрыгивания и свечения.
        let dictating: Bool = {
            if case .recording = DictationService.shared.activity { return true }
            return false
        }()
        ReminderCenter.shared.pending = MeetingReminder(id: "\(event.id)@start", event: event, lead: 0)
        if settings.reminderSound != TimerSounds.silent {
            TimerSounds.shared.play(settings.reminderSound)
        }
        if settings.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        if settings.meetingStartPeek, !dictating {
            window.peek(seconds: Double(settings.meetingStartPeekSeconds))
        } else {
            window.nudge()
        }
        reminderTask?.cancel()
        reminderTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            if ReminderCenter.shared.pending?.lead == 0 { ReminderCenter.shared.dismiss() }
        }
    }

    private func reminderDismissed() {
        reminderTask?.cancel()
    }

    // MARK: - Snapshots (debug)

    func snapshotCompact(path: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            snapshot(to: path)
        }
    }

    func expandAndSnapshot(path: String) {
        holdOpen = ProcessInfo.processInfo.environment["ISLAND_HOLD_OPEN"] != nil
        window.pinned = holdOpen
        withAnimation(nil) { state.expanded = true }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            snapshot(to: path)
            if let second = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT_2"], !second.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                snapshot(to: second)
            }
            if let every = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT_EVERY"],
               let seconds = Double(every), seconds > 0 {
                self.liveSnapshotTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
                    Task { @MainActor in self.snapshot(to: "/tmp/island-live.png") }
                }
            }
        }
    }

    private func snapshot(to path: String) {
        guard let view = window.panel.contentView else {
            log("snapshot skipped: no view")
            return
        }
        let rect = view.bounds
        guard rect.width > 1, let rep = view.bitmapImageRepForCachingDisplay(in: rect) else {
            log("snapshot skipped: no bitmap rep")
            return
        }
        view.cacheDisplay(in: rect, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            log("snapshot skipped: png encode failed")
            return
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            log("snapshot \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)p")
        } catch {
            log("snapshot write failed: \(error.localizedDescription)")
        }
    }
}
