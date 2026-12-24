import Foundation

/// An agent asks whether it may do something. It travels over a local socket, from a source's hook
/// to the app, and is never written to disk.
public struct ApprovalRequest: Codable, Equatable, Sendable {
    public static let maxLength = 64 * 1024

    public var source: String
    /// Identifier of the agent, as in its state file.
    public var id: String
    public var tool: String
    /// Everything that would be done, as it must be shown to the user.
    public var text: String
    /// Set when the agent asks questions rather than for a permission.
    public var questions: [Question]?

    public struct Question: Codable, Equatable, Sendable {
        public struct Option: Codable, Equatable, Sendable {
            public var label: String
            public var description: String?

            public init(label: String, description: String?) {
                self.label = label
                self.description = description
            }
        }

        public var question: String
        public var options: [Option]
        public var multiSelect: Bool

        public init(question: String, options: [Option], multiSelect: Bool) {
            self.question = question
            self.options = options
            self.multiSelect = multiSelect
        }
    }

    public init(source: String, id: String, tool: String, text: String, questions: [Question]? = nil) {
        self.source = source
        self.id = id
        self.tool = tool
        self.text = text
        self.questions = questions
    }

    public var key: String { source + "/" + id }
}

public enum ApprovalDecision: Codable, Equatable, Sendable {
    case allow, deny
    /// For each question, the positions of the chosen options.
    case answer([[Int]])
}

/// A Unix socket that only this user can reach. One request and one answer per connection, each on
/// a line of its own.
public enum ApprovalSocket {
    public static var defaultURL: URL { StateDirectory.supportURL.appendingPathComponent("approval.sock") }

    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, length) == 0 }
        }
    }

    private static func open() -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        // Writing to a closed connection must fail, not kill the process.
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
    }

    public static func listen(at url: URL) -> Int32? {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        unlink(url.path)
        let descriptor = open()
        guard withAddress(url.path, { bind(descriptor, $0, $1) }), chmod(url.path, 0o600) == 0,
              Darwin.listen(descriptor, 16) == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    public static func connect(to url: URL) -> Int32? {
        let descriptor = open()
        guard withAddress(url.path, { Darwin.connect(descriptor, $0, $1) }) else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    /// The process at the other end.
    public static func peer(of descriptor: Int32) -> Int32? {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 ? pid : nil
    }

    @discardableResult
    public static func send<T: Encodable>(_ value: T, to descriptor: Int32) -> Bool {
        guard var data = try? JSONEncoder().encode(value) else { return false }
        data.append(0x0A) // JSON escapes newlines, so this one ends the message.
        return data.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = write(descriptor, buffer.baseAddress! + sent, buffer.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    /// Waits for one line. Nil if the other end closes first or sends too much.
    public static func receive<T: Decodable>(_ type: T.Type, from descriptor: Int32) -> T? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= ApprovalRequest.maxLength {
            let count = read(descriptor, &buffer, buffer.count)
            if count <= 0 { return nil }
            data.append(contentsOf: buffer[0..<count])
            if let end = data.firstIndex(of: 0x0A) { return try? JSONDecoder().decode(type, from: data[..<end]) }
        }
        return nil
    }
}
