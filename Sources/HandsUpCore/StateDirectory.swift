import Foundation

/// The folder through which sources and the app communicate: one JSON file per agent.
public struct StateDirectory: Sendable {
    public static let maxFileSize = 64 * 1024

    public let url: URL

    public init(url: URL = StateDirectory.defaultURL) { self.url = url }

    public static var supportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HandsUp", isDirectory: true)
    }

    public static var defaultURL: URL {
        supportURL.appendingPathComponent("agents", isDirectory: true)
    }

    public func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    public static func fileName(source: String, id: String) -> String {
        func clean(_ s: String) -> String {
            String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }.prefix(100))
        }
        return clean(source) + "." + clean(id) + ".json"
    }

    /// Atomic, so a reader never sees half a file.
    public func write(_ record: AgentRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let file = url.appendingPathComponent(Self.fileName(source: record.source, id: record.id))
        try encoder.encode(record).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func remove(source: String, id: String) {
        try? FileManager.default.removeItem(at: url.appendingPathComponent(Self.fileName(source: source, id: id)))
    }

    public func files(source: String? = nil) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.filter { $0.pathExtension == "json" && (source == nil || $0.lastPathComponent.hasPrefix(source! + ".")) }
    }

    /// Every readable record whose process is still alive. Bad files are skipped.
    public func load(isAlive: (Int32) -> Bool = ProcessProbe.isAlive) -> [AgentRecord] {
        var byKey: [String: AgentRecord] = [:]
        for file in files() {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maxFileSize,
                  let data = try? Data(contentsOf: file),
                  let record = try? JSONDecoder().decode(AgentRecord.self, from: data),
                  record.version == AgentRecord.currentVersion
            else { continue }
            if let pid = record.pid, !isAlive(pid) { continue }
            byKey[record.key] = record
        }
        return Array(byKey.values)
    }
}

public enum ProcessProbe {
    public static func isAlive(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    /// Unix time at which the process started. With the number, it tells a process from a later one
    /// that was given the same number.
    public static func started(_ pid: Int32) -> Double? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }
}
