import Foundation

/// How much of one allowance has been used.
public struct UsageLimit: Codable, Equatable, Sendable {
    public var name: String
    /// From 0 to 100.
    public var percent: Int
    /// When the allowance starts over, as text meant to be shown.
    public var resets: String?

    public init(name: String, percent: Int, resets: String? = nil) {
        self.name = name
        self.percent = percent
        self.resets = resets
    }
}

/// The allowances of one source. See docs/state-format.md.
public struct UsageReport: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// A report older than this is no longer shown.
    public static let lifetime: TimeInterval = 5 * 60 * 60

    public var version: Int
    public var source: String
    /// Unix time, in seconds, at which the figures were read.
    public var updated: Double
    public var limits: [UsageLimit]

    public init(source: String, updated: Double, limits: [UsageLimit]) {
        self.version = Self.currentVersion
        self.source = source
        self.updated = updated
        self.limits = limits
    }
}

/// One JSON file per source, next to the agents' folder.
public struct UsageDirectory: Sendable {
    public let url: URL

    public init(url: URL = StateDirectory.supportURL.appendingPathComponent("usage", isDirectory: true)) { self.url = url }

    private func file(source: String) -> URL { url.appendingPathComponent(source + ".json") }

    public func write(_ report: UsageReport) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(report).write(to: file(source: report.source), options: .atomic)
    }

    public func remove(source: String) {
        try? FileManager.default.removeItem(at: file(source: source))
    }

    /// Every recent report, in a fixed order. Bad files are skipped.
    public func load(now: Date = Date()) -> [UsageReport] {
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file -> UsageReport? in
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= StateDirectory.maxFileSize,
                  let data = try? Data(contentsOf: file),
                  let report = try? JSONDecoder().decode(UsageReport.self, from: data),
                  report.version == UsageReport.currentVersion,
                  now.timeIntervalSince1970 - report.updated < UsageReport.lifetime
            else { return nil }
            return report
        }.sorted { $0.source < $1.source }
    }
}
