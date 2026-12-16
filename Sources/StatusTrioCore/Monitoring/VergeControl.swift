import AppKit
import ApplicationServices

/// Prefer Verge's own checked menu items for client settings. This lets
/// Verge keep its persistent configuration and the system service in sync.
enum VergeControl: Sendable {
    case systemProxy, tun
    static let identifier = "io.github.clash-verge-rev.clash-verge-rev"

    func value(_ info: ClashOverview) -> Bool {
        self == .tun ? info.tun : info.systemProxy
    }

    @MainActor
    static func open() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private var titles: [String] {
        switch self {
        case .systemProxy: ["系统代理", "系統代理", "System Proxy", "系统代理模式", "System Proxy Mode"]
        case .tun: ["虚拟网卡模式", "虚拟网卡", "虛擬網卡模式", "虛擬網卡", "TUN 模式", "Tun Mode", "TUN Mode", "TUN"]
        }
    }

    @MainActor
    static func invoke(_ option: VergeControl, desired: Bool) async -> Bool {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first,
              app.bundleURL?.standardizedFileURL == NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: identifier)?.standardizedFileURL else { return false }
        let pid = app.processIdentifier
        // Opening Verge's own menu may close our popover. Complete only the
        // single explicit click, scoped to this PID, even when our panel hides.
        return await Task.detached(priority: .userInitiated) {
            option.perform(pid: pid, desired: desired)
        }.value
    }

    private func perform(pid: pid_t, desired: Bool) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
            return result
        }
        func children(_ item: AXUIElement) -> [AXUIElement] {
            attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard let bar = attribute(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return false }
        let extras = children(bar as! AXUIElement)
        guard extras.count == 1, let status = extras.first else { return false }
        func menu() -> AXUIElement? {
            children(status).first { attribute($0, kAXRoleAttribute) as? String == kAXMenuRole }
        }
        let shouldOpen = menu() == nil
        if shouldOpen {
            let shown = AXUIElementPerformAction(status, kAXShowMenuAction as CFString)
            if shown == .actionUnsupported {
                _ = AXUIElementPerformAction(status, kAXPressAction as CFString)
            }
            for _ in 0..<8 where menu() == nil { Thread.sleep(forTimeInterval: 0.05) }
        }
        guard let list = menu() else { return false }
        var acted = false
        defer {
            if shouldOpen && !acted { _ = AXUIElementPerformAction(list, kAXCancelAction as CFString) }
        }
        let rows = children(list)
        let matches = rows.filter {
            guard let label = attribute($0, kAXTitleAttribute) as? String else { return false }
            return titles.contains(label)
        }
        guard matches.count == 1, let item = matches.first,
              attribute(item, kAXEnabledAttribute) as? Bool == true else { return false }
        let marked = !(attribute(item, kAXMenuItemMarkCharAttribute) as? String ?? "").isEmpty
        guard marked != desired else { return false }
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        acted = result == .success || result == .cannotComplete
        return acted
    }
}
