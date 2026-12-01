import CoreAudio
import Darwin
import Foundation

/// Кто прямо сейчас выводит звук — по данным CoreAudio, а не плеера.
///
/// MediaRemote знает одну «выбранную» сессию на приложение, а macOS ещё и держит
/// выбранным последний поставленный на паузу плеер. Поэтому «вкладка B на паузе»
/// не значит «ничего не играет»: соседняя вкладка или другое приложение может
/// продолжать звучать. CoreAudio (macOS 14.2+) отдаёт по каждому процессу флаг
/// `kAudioProcessPropertyIsRunningOutput` — это и есть правда о звуке.
///
/// Браузеры выводят звук из вспомогательного процесса (Chromium — «Helper (Audio)»,
/// Safari — `com.apple.WebKit.GPU`), поэтому процесс приложения ищем и по PID,
/// и по цепочке родителей, и по префиксу bundle ID.
enum AudioActivity {
    struct Output: Equatable {
        var pid: pid_t
        var bundleID: String
        /// PID процесса и его предков (без launchd).
        var lineage: Set<pid_t>
    }

    /// Процессы, у которых сейчас идёт вывод звука. nil — система не умеет (до 14.2).
    static func outputs() -> [Output]? {
        guard #available(macOS 14.2, *) else { return nil }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !objects.isEmpty,
              AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }

        let ownPID = getpid()
        return objects.compactMap { object in
            guard read(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 else { return nil }
            let pid = read(object, kAudioProcessPropertyPID, pid_t(-1))
            guard pid > 0, pid != ownPID else { return nil }
            let bundle = readString(object, kAudioProcessPropertyBundleID) ?? ""
            return Output(pid: pid, bundleID: bundle, lineage: lineage(of: pid))
        }
    }

    /// Звучит ли приложение: его процесс, дочерний процесс или helper с тем же bundle ID.
    static func isOutputting(_ outputs: [Output], pid: pid_t?, bundleIDs: [String]) -> Bool {
        let ids = bundleIDs.filter { !$0.isEmpty }
        return outputs.contains { output in
            if let pid, pid > 0, output.lineage.contains(pid) { return true }
            return ids.contains { id in output.bundleID == id || output.bundleID.hasPrefix(id + ".") }
        }
    }

    // MARK: - Helpers

    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ fallback: T) -> T {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = fallback
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : fallback
    }

    private static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func lineage(of pid: pid_t) -> Set<pid_t> {
        var result: Set<pid_t> = [pid]
        var current = pid
        for _ in 0..<6 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            let parent = pid_t(info.pbi_ppid)
            guard parent > 1, !result.contains(parent) else { break }
            result.insert(parent)
            current = parent
        }
        return result
    }
}
