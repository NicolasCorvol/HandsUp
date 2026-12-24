import Foundation

/// Decides what a click may open. State files are data from another program, so a step is only
/// followed when it cannot start a program or run a script.
public enum OpenStepValidator {
    public enum Action: Equatable {
        case activate(app: String)
        case openPath(URL, app: String)
        case openURL(URL)
    }

    static let refusedSchemes: Set<String> = ["file", "javascript", "data", "shell", "ssh", "telnet", "x-man-page"]

    public static func action(for step: OpenStep) -> Action? {
        if let text = step.url {
            guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  !refusedSchemes.contains(scheme) else { return nil }
            return .openURL(url)
        }
        guard let app = step.app, !app.isEmpty else { return nil }
        guard let path = step.path else { return .activate(app: app) }
        guard path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        if isDirectory.boolValue {
            let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            return isPackage ? nil : .openPath(url, app: app)
        }
        return url.pathExtension == "code-workspace" ? .openPath(url, app: app) : nil
    }
}
