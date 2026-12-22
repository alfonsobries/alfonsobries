import Darwin
import Foundation

nonisolated struct ProcessEntry: Sendable, Equatable {
    let pid: Int32
    let parent: Int32
    let started: Date
    /// What macOS charges to it, compressed and swapped included. The resident
    /// size that `ps` prints leaves those out.
    let memory: Int64
    let program: String
    let command: String
    let folder: String
    /// Frozen by a signal: open, but doing nothing.
    var isStopped = false

    var name: String { (program as NSString).lastPathComponent }
}

/// Every process of this person, read straight from the system.
nonisolated enum ProcessTable {
    static func read(of person: uid_t = getuid()) -> [ProcessEntry] {
        let room = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: room)
        let count = Int(proc_listallpids(&pids, Int32(room * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, count)).compactMap { entry($0, of: person) }
    }

    static func entry(_ pid: Int32, of person: uid_t = getuid()) -> ProcessEntry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == person, info.pbi_status != UInt32(SZOMB) else { return nil }
        var usage = rusage_info_v4()
        let isRead = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } } == 0
        let (program, command) = arguments(pid)
        return ProcessEntry(pid: pid, parent: Int32(bitPattern: info.pbi_ppid), started: Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)), memory: isRead ? Int64(usage.ri_phys_footprint) : 0,
                            program: program, command: command, folder: folder(pid), isStopped: info.pbi_status == UInt32(SSTOP))
    }

    private static func folder(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The count, the program, some padding and then each argument.
    private static func arguments(_ pid: Int32) -> (program: String, command: String) {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return ("", "") }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return ("", "") }
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let parts = bytes[4 ..< size].split(separator: 0, maxSplits: count + 1, omittingEmptySubsequences: true)
        let text = parts.prefix(count + 1).map { String(decoding: $0, as: UTF8.self) }
        return (text.first ?? "", text.dropFirst().joined(separator: " "))
    }
}

/// How full the memory is, as Activity Monitor counts it.
nonisolated struct MemoryStatus: Codable, Equatable, Sendable {
    enum Pressure: String, Codable, Sendable { case normal, high, critical }

    var total: Int64 = 0
    var used: Int64 = 0
    var swap: Int64 = 0
    var pressure = Pressure.normal

    static func read() -> MemoryStatus {
        var status = MemoryStatus(total: Int64(ProcessInfo.processInfo.physicalMemory))
        var numbers = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let isRead = withUnsafeMutablePointer(to: &numbers) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } } == KERN_SUCCESS
        if isRead {
            // What files left cached is given back at once, so it isn't in use.
            let pages = Int64(numbers.internal_page_count) - Int64(numbers.purgeable_count) + Int64(numbers.wire_count) + Int64(numbers.compressor_page_count)
            status.used = min(status.total, max(0, pages * Int64(getpagesize())))
        }
        var swap = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { status.swap = Int64(swap.xsu_used) }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { status.pressure = level >= 4 ? .critical : level >= 2 ? .high : .normal }
        return status
    }

    var isLow: Bool { pressure != .normal || swap > total / 5 }
    var title: String { switch pressure { case .critical: "Casi llena"; case .high: "Muy cargada"; case .normal: swap > total / 5 ? "Usa mucho disco" : "Bien" } }
}
