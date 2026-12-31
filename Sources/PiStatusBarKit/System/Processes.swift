import Foundation
import Darwin

// What the kernel says about the programs that run: Codex, OpenCode and Antigravity keep
// no file with their process in it, so the app looks for them.
enum Processes {
    static func all() -> [Int32] { pids(PROC_UID_ONLY, getuid()) } // this user's
    static func children(_ pid: Int32) -> [Int32] { pids(PROC_PPID_ONLY, UInt32(pid)) }
    static func hasTerminal(_ info: proc_bsdinfo) -> Bool { info.e_tdev != UInt32.max }

    // The word after the program's name, whether it was started with one of these
    // options ("p" is -p), and one variable of its environment. The kernel hands out all
    // of it in one piece; nothing else leaves here.
    static func firstArgument(_ pid: Int32) -> String? { arguments(pid).first }
    static func hasOption(_ pid: Int32, _ names: Set<String>) -> Bool {
        arguments(pid).contains { $0.hasPrefix("-") && names.contains(String($0.prefix { $0 != "=" }.drop { $0 == "-" })) }
    }
    static func variable(_ name: String, of pid: Int32) -> String? {
        words(pid).environment.first { $0.starts(with: Array((name + "=").utf8)) }.map { String(decoding: $0.dropFirst(name.utf8.count + 1), as: UTF8.self) }
    }
    private static func arguments(_ pid: Int32) -> [String] {
        words(pid).arguments.dropFirst().map { String(decoding: $0, as: UTF8.self) }
    }
    private static func words(_ pid: Int32) -> (arguments: ArraySlice<ArraySlice<UInt8>>, environment: ArraySlice<ArraySlice<UInt8>>) {
        var key = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&key, 3, nil, &size, nil, 0) == 0, size > 4 else { return ([], []) }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&key, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return ([], []) }
        // How many there are, the program's path, zeros, each argument, and the environment.
        let count = max(0, Int(bytes.withUnsafeBytes { $0.load(as: Int32.self) }))
        let words = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }.split(separator: 0, omittingEmptySubsequences: false)
        return (words.prefix(count), words.dropFirst(count))
    }

    // Its terminal, like /dev/ttys002.
    static func tty(_ pid: Int32) -> String? {
        info(pid).flatMap { hasTerminal($0) ? devname(dev_t(bitPattern: $0.e_tdev), S_IFCHR) : nil }.map { "/dev/" + String(cString: $0) }
    }

    private static func pids(_ kind: Int32, _ value: UInt32) -> [Int32] {
        var list = [Int32](repeating: 0, count: 4096)
        let bytes = proc_listpids(UInt32(kind), value, &list, Int32(list.count * MemoryLayout<Int32>.size))
        return list.prefix(max(0, Int(bytes)) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    static func name(_ pid: Int32) -> String {
        var name = [CChar](repeating: 0, count: 64)
        return proc_name(pid, &name, 64) > 0 ? String(cString: name) : ""
    }

    static func path(_ pid: Int32) -> String? {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : nil
    }

    static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }
    static func start(_ info: proc_bsdinfo) -> Double { Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6 }

    static func folder(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return text(&info.pvi_cdir.vip_path)
    }

    // A folder as `openFiles` names it: many keep an agent's folder as a link to another.
    static func real(_ folder: String) -> String {
        guard let path = realpath(folder, nil) else { return folder }
        defer { free(path) }
        return String(cString: path)
    }

    static func openFiles(_ pid: Int32) -> [String] {
        let each = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: max(0, Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0))) / each)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * each))
        return list.prefix(max(0, Int(bytes)) / each).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { file in
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return text(&info.pvip.vip_path)
        }
    }

    // The kernel's fixed field of characters.
    private static func text<T>(_ field: inout T) -> String {
        withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
