// Modified by SwiftEverything for Status Trio Plus.
import AppKit

/// The panel releases its view when closed. Keep active switches and the
/// cleaning overlay alive independently of that view.
@MainActor
final class PersonalActions: NSObject, ObservableObject {
    static let shared = PersonalActions()
    @Published private(set) var active: Set<QuickActionID> = [] {
        didSet {
            let keyboardCleaningActive = active.contains(.cleanKeyboard)
            if keyboardCleaningActive != oldValue.contains(.cleanKeyboard) {
                screen.updateKeyboardCleaning(keyboardCleaningActive)
            }
        }
    }
    @Published private(set) var message: LocalizationKey?
    /// Whether the Accessibility grant the keyboard filter needs is in place.
    /// Re-read when the app becomes active again, so granting it in System
    /// Settings updates the panel and the Settings notice without a relaunch.
    @Published private(set) var accessibilityGranted = AccessibilityPermission.isGranted
    @Published private(set) var touchSupported = false
    @Published private(set) var logoEnabled: Bool?
    @Published private(set) var applyingLogo = false
    private let touch = DisplayTouchLock()
    private lazy var logo = LidLogoLight()
    private let screen = CleaningScreen()
    private let keyboard = DesktopInput()
    private let keyboardHint = CleaningKeyboardHint()

    override init() {
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(stopAll), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displaySleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayAwake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stopAll),
            name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPermissions),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func screenChanged() {
        screen.updateDisplay()
    }

    @objc private func stopAll() {
        endLogoAdjustment()
        for action in active { stop(action) }
    }

    @objc func refreshPermissions() {
        let granted = AccessibilityPermission.isGranted
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }

    func refreshHardware(for actions: [QuickActionID]) {
        if actions.contains(.disableTouch) {
            let supported = active.contains(.disableTouch) || DisplayTouchLock.findDisplay() != nil
            if supported != touchSupported { touchSupported = supported }
        }
        if actions.contains(.logoLight), !applyingLogo {
            let next = logo?.read()
            if next != logoEnabled { logoEnabled = next }
        }
    }

    func isOn(_ action: QuickActionID) -> Bool {
        action == .logoLight ? logoEnabled == true : active.contains(action)
    }

    private var logoTask: Task<Void, Never>?
    private var lastLevel = 100
    private var resumeLevel: Int?

    func currentLogoLevel() -> Int? {
        guard let logo, logo.canDim, let enabled = logo.read(), let factor = logo.factor else { return nil }
        guard enabled else { return 0 }
        let measured = max(1, Int((factor * 100).rounded()))
        return abs(lastLevel - measured) <= 2 ? lastLevel : measured
    }

    private func toggleLogo() {
        guard !applyingLogo else { return }
        guard let current = logo?.read() else { message = .personalUnavailable; return }
        changeLogoLevel(current ? 0 : lastLevel, fromSlider: false)
    }

    func changeLogoLevel(_ level: Int, fromSlider: Bool = true) {
        guard let logo, (0...100).contains(level) else { return }
        clearMessage()
        logoTask?.cancel()
        applyingLogo = true
        logoTask = Task { [weak self] in
            // Coalesce a drag. Its last value must always be applied even
            // when AppKit closes the menu before the light finishes fading.
            if fromSlider { try? await Task.sleep(for: .milliseconds(65)) }
            guard !Task.isCancelled, let self else { return }
            var applied = false
            defer {
                if !Task.isCancelled {
                    self.logoEnabled = logo.read()
                    self.applyingLogo = false
                    self.logoTask = nil
                    if !applied { self.message = .personalUnavailable }
                }
            }
            let enabled = level > 0
            guard let wasOn = logo.read() else { return }
            if wasOn != enabled {
                guard logo.set(enabled) else { return }
                for delay in [80, 160, 320] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled else { return }
                    if logo.read() == enabled { break }
                }
            }
            guard logo.read() == enabled else { return }
            if !enabled {
                logo.releaseBrightness()
                applied = true
            } else if level == 100 && !fromSlider {
                logo.releaseBrightness()
                applied = true
            } else {
                applied = await logo.adjust(to: level)
            }
            if applied && enabled && !Task.isCancelled { self.lastLevel = level }
        }
    }

    private func endLogoAdjustment() {
        logoTask?.cancel()
        logoTask = nil
        applyingLogo = false
        logo?.releaseBrightness()
    }

    @objc private func displaySleeping() {
        if lastLevel < 100 && logo?.read() == true { resumeLevel = lastLevel }
        endLogoAdjustment()
    }

    @objc private func displayAwake() {
        guard let level = resumeLevel else { return }
        resumeLevel = nil
        if logo?.read() == true { changeLogoLevel(level) }
    }

    func clearMessage() {
        if message != nil { message = nil }
    }

    func stopHiddenActions(keeping visible: [QuickActionID]) {
        if !visible.contains(.logoLight) {
            resumeLevel = nil
            endLogoAdjustment()
        }
        for action in active.subtracting(visible) { stop(action) }
    }

    private func stop(_ action: QuickActionID) {
        switch action {
        case .cleanScreen: screen.hide()
        case .disableTouch: touch.unlock()
        case .cleanKeyboard:
            keyboard.stop()
            keyboardHint.hide()
        default: return
        }
        active.remove(action)
    }

    func toggle(_ action: QuickActionID, localization: Localization) {
        clearMessage()
        if action == .logoLight { toggleLogo(); return }
        if isOn(action) { stop(action); return }
        if action == .cleanKeyboard, !accessibilityGranted {
            if !AccessibilityPermission.requestAccessibilityGrant() { message = .personalPermission }
            refreshPermissions()
            return
        }

        let started: Bool
        let interrupted = { [weak self] in
            self?.stop(action)
            self?.message = .personalInterrupted
        }
        switch action {
        case .disableTouch:
            started = touch.lock()
        case .cleanScreen:
            started = screen.show(
                localization: localization,
                keyboardCleaningActive: isOn(.cleanKeyboard)
            ) { [weak self] in
                self?.stop(.cleanScreen)
            }
        case .cleanKeyboard:
            started = keyboard.start(events: [.keyDown, .keyUp, .flagsChanged], filtering: true,
                                     interrupted: interrupted) { [weak self] type, event in
                guard let self, self.isOn(.cleanKeyboard) else { return false }
                if self.isOn(.cleanScreen), type == .keyDown, ScreenExitHotKey.isExitKey(event),
                   event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    // Close the overlay after the event tap returns the key as consumed.
                    DispatchQueue.main.async { [weak self] in self?.stop(.cleanScreen) }
                }
                return true
            }
        default:
            return
        }
        guard started else { message = .personalUnavailable; return }
        active.insert(action)
        if action == .cleanKeyboard {
            keyboardHint.show(
                text: localization.string(.personalCleanKeyboard),
                unlock: localization.string(.personalUnlock)
            ) { [weak self] in
                self?.stop(.cleanKeyboard)
            }
        }
    }
}
