import Darwin
import Foundation

/// Read-only questions about running processes, through libproc.
public struct ProcessInspector {
    public init() {}

    /// The short form, because the full one is refused for another user's process: Terminal starts
    /// each tab through `login`, which runs as root.
    public func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbsi_ppid)
    }

    /// The terminal device a process is attached to, such as /dev/ttys003.
    public func tty(of pid: Int32) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.e_tdev != UInt32.max,
              let name = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    public func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// Identifier of the application a process belongs to, looking up through its parents.
    public func owningApp(of pid: Int32) -> String? {
        var current = pid
        for _ in 0..<12 {
            guard current > 1, let next = parent(of: current) else { return nil }
            if let path = path(current), let end = path.range(of: ".app/"),
               let id = Bundle(path: String(path[..<end.lowerBound]) + ".app")?.bundleIdentifier {
                return id
            }
            current = next
        }
        return nil
    }

    /// VS Code gives each window's extension host its own log folder, .../logs/<date>/window<N>/.
    /// N is the number that `windowId` expects in a vscode:// link.
    public func windowNumber(extensionHost pid: Int32) -> Int? {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard used > 0 else { return nil }
        for fd in list.prefix(Int(used) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var vnode = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &vnode, size) == size else { continue }
            let path = withUnsafePointer(to: &vnode.pvip.vip_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if let number = Self.windowNumber(inLogPath: path) { return number }
        }
        return nil
    }

    public static func windowNumber(inLogPath path: String) -> Int? {
        guard let match = path.firstMatch(of: #/\/logs\/[^\/]+\/window(\d+)\//#) else { return nil }
        return Int(match.1)
    }
}
