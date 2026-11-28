import AppKit
import IOKit.ps
import SwiftUI

/// Minimal system metrics without any TCC permission: CPU via host_processor_info,
/// memory via host_statistics64, disk via URL resource values, battery via IOPS.
final class SystemStats: ObservableObject, @unchecked Sendable {
    static let shared = SystemStats()

    @Published var cpuLoad: Double = 0          // 0...1
    @Published var memUsedGB: Double = 0
    @Published var memTotalGB: Double = 0
    @Published var diskFreeGB: Double = 0
    @Published var diskTotalGB: Double = 0
    @Published var batteryPercent: Int = 0
    @Published var batteryCharging: Bool = false

    private var prevTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
    private var timer: Timer?

    func start() {
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.sample()
        }
    }

    func sample() {
        let cpu = Self.cpuLoad(previous: &prevTicks)
        let mem = Self.memory()
        let disk = Self.diskFree()
        let bat = Self.battery()

        DispatchQueue.main.async {
            if let cpu { self.cpuLoad = cpu }
            if let mem { self.memUsedGB = mem.used; self.memTotalGB = mem.total }
            if let disk { self.diskFreeGB = disk }
            if self.diskTotalGB == 0, let total = Self.diskTotal() { self.diskTotalGB = total }
            if let bat { self.batteryPercent = bat.percent; self.batteryCharging = bat.charging }
        }
    }

    private static func cpuLoad(previous: inout (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?) -> Double? {
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &size)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let ticks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) = (
            info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3
        )
        defer { previous = ticks }
        guard let prev = previous else { return nil }

        let user = Double(ticks.user &- prev.user)
        let system = Double(ticks.system &- prev.system)
        let idle = Double(ticks.idle &- prev.idle)
        let nice = Double(ticks.nice &- prev.nice)
        let total = user + system + idle + nice
        guard total > 0 else { return nil }
        return (user + system + nice) / total
    }

    private static func memory() -> (used: Double, total: Double)? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        var rawPageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &rawPageSize)
        let pageSize = Double(rawPageSize)
        let active = Double(stats.active_count) * pageSize
        let wired = Double(stats.wire_count) * pageSize
        let compressed = Double(stats.compressor_page_count) * pageSize
        let gb = 1024.0 * 1024.0 * 1024.0
        let total = Double(ProcessInfo.processInfo.physicalMemory) / gb
        return ((active + wired + compressed) / gb, total)
    }

    private static func diskFree() -> Double? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return Double(free) / (1000.0 * 1000.0 * 1000.0)
    }

    private static func diskTotal() -> Double? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let total = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity else { return nil }
        return Double(total) / (1000.0 * 1000.0 * 1000.0)
    }

    private static func battery() -> (percent: Int, charging: Bool)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }
            let capacity = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let percent = max > 0 ? Int((Double(capacity) / Double(max) * 100).rounded()) : capacity
            return (percent, charging)
        }
        return nil
    }
}
