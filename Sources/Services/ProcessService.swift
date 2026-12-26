import Darwin
import Foundation

public enum ProcessService {
    public static func identity(pid: Int32) -> ProcessIdentity? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        return make(info)
    }

    /// Processes owned by the current user, read once on request.
    public static func all() -> [ProcessIdentity] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_proc.p_pid != getpid() && $0.kp_proc.p_stat != SZOMB }
            .map(make)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func make(_ info: kinfo_proc) -> ProcessIdentity {
        let pid = info.kp_proc.p_pid
        var path = [CChar](repeating: 0, count: 4096)
        var name = ""
        if proc_pidpath(pid, &path, UInt32(path.count)) > 0 { name = (String(cString: path) as NSString).lastPathComponent }
        if name.isEmpty {
            var comm = info.kp_proc.p_comm
            name = withUnsafePointer(to: &comm) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) } }
        }
        let start = info.kp_proc.p_starttime
        return ProcessIdentity(pid: pid, startTime: Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec), name: name)
    }

    public static func isAlive(_ identity: ProcessIdentity) -> Bool {
        self.identity(pid: identity.pid)?.startTime == identity.startTime
    }
}
