import Foundation

/// VS Code builds that share the same link format and settings layout.
public struct Editor {
    public var bundleID: String
    public var scheme: String
    var supportFolder: String

    public static let known = [
        Editor(bundleID: "com.microsoft.VSCode", scheme: "vscode", supportFolder: "Code"),
        Editor(bundleID: "com.microsoft.VSCodeInsiders", scheme: "vscode-insiders", supportFolder: "Code - Insiders"),
    ]
}

/// Finds which open window holds a folder, from VS Code's own list of open windows. Only something
/// that is already open is returned: opening anything else would create a new window.
public struct EditorWindows {
    struct Storage: Decodable {
        struct State: Decodable {
            var lastActiveWindow: Window?
            var openedWindows: [Window]?
        }
        struct Window: Decodable {
            var folder: String?
            var workspaceIdentifier: Workspace?
        }
        struct Workspace: Decodable { var configURIPath: String? }
        var windowsState: State?
    }

    struct WorkspaceFile: Decodable {
        struct Folder: Decodable { var path: String? }
        var folders: [Folder]?
    }

    var storageURL: URL

    public init(editor: Editor) {
        storageURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(editor.supportFolder)/User/globalStorage/storage.json")
    }

    public init(storageURL: URL) { self.storageURL = storageURL }

    public func openPath(containing cwd: String) -> String? {
        guard let data = try? Data(contentsOf: storageURL),
              let state = (try? JSONDecoder().decode(Storage.self, from: data))?.windowsState else { return nil }
        var best: (root: String, open: String)?
        func consider(root: String, open: String) {
            guard Self.contains(root, cwd), root.count > (best?.root.count ?? 0) else { return }
            best = (root, open)
        }
        for window in (state.openedWindows ?? []) + [state.lastActiveWindow].compactMap({ $0 }) {
            if let folder = Self.filePath(window.folder) { consider(root: folder, open: folder) }
            if let file = Self.filePath(window.workspaceIdentifier?.configURIPath) {
                for root in Self.roots(ofWorkspace: file) { consider(root: root, open: file) }
            }
        }
        return best?.open
    }

    static func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    static func filePath(_ uri: String?) -> String? {
        guard let uri, let url = URL(string: uri), url.isFileURL else { return nil }
        return url.path
    }

    static func roots(ofWorkspace file: String) -> [String] {
        let options: JSONDecoder = { let d = JSONDecoder(); d.allowsJSON5 = true; return d }()
        guard let data = FileManager.default.contents(atPath: file),
              let workspace = try? options.decode(WorkspaceFile.self, from: data) else { return [] }
        let base = URL(fileURLWithPath: file).deletingLastPathComponent()
        return (workspace.folders ?? []).compactMap { $0.path }
            .map { URL(fileURLWithPath: $0, relativeTo: base).standardizedFileURL.path }
    }
}
