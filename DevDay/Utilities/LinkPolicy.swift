import Foundation

enum LinkPolicy {
    /// Linear links (and the `linear://` scheme) can trigger the system App Store
    /// search prompt on machines without the Linear desktop app. Never hand them
    /// to LaunchServices or a web view.
    static func isBlocked(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "linear" { return true }
        let host = url.host?.lowercased() ?? ""
        return host == "linear.app" || host.hasSuffix(".linear.app")
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && !isBlocked(url)
    }

    static func canOpenExternally(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && !isBlocked(url)
    }
}
