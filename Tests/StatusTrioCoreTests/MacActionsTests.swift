import AppKit
import XCTest
@testable import StatusTrioCore

@MainActor
final class MacActionsTests: XCTestCase {
    func testFirstLaunchAndSavedSelection() {
        let seed = SettingsStore.resolvedQuickActionConfiguration(
            storedOrder: nil, storedEnabled: nil, legacyShowsKeepScreenButton: true,
            legacyShowsLidSleepButton: true, customMac: true)
        let first: [QuickActionID] = [.disableTouch, .logoLight, .cleanKeyboard]
        XCTAssertEqual(Array(seed.enabled.prefix(3)), first)
        XCTAssertEqual(seed.enabled, first + QuickActionID.defaultEnabledOrder)
        XCTAssertEqual(Set(seed.order), Set(QuickActionID.allCases))
        XCTAssertEqual(seed.order.count, QuickActionID.allCases.count)
        let saved = SettingsStore.resolvedQuickActionConfiguration(
            storedOrder: ["logoLight", "disableTouch"], storedEnabled: ["logoLight"],
            legacyShowsKeepScreenButton: true, legacyShowsLidSleepButton: true, customMac: true)
        XCTAssertEqual(saved.enabled, [.logoLight])
        XCTAssertEqual(saved.order.first, .logoLight)
    }

    func testKeyboardCleaningIsAManualSwitch() {
        XCTAssertEqual(QuickActionID.cleanKeyboard.interaction, .instantToggle)
        XCTAssertFalse(QuickActionID.cleanKeyboard.isTimed)
        XCTAssertFalse(QuickActionID.cleanKeyboard.interaction.hasContextMenu)
    }

    func testOnlyTheInternalDisplayCanBeLocked() {
        XCTAssertTrue(DisplayTouchLock.matches(product: "Kiwi", builtIn: true, page: 13, usage: 4))
        XCTAssertFalse(DisplayTouchLock.matches(product: "Kiwi", builtIn: false, page: 13, usage: 4))
        XCTAssertFalse(DisplayTouchLock.matches(product: "Touch Bar", builtIn: true, page: 13, usage: 4))
        XCTAssertFalse(DisplayTouchLock.matches(product: "Kiwi", builtIn: true, page: 13, usage: 5))
        XCTAssertFalse(DisplayTouchLock.matches(product: "Kiwi", builtIn: true, page: 1, usage: 6))
    }

    func testUnknownLogoModesAreUnavailable() {
        XCTAssertEqual(LidLogoLight.enabled(mode: 0), false)
        XCTAssertEqual(LidLogoLight.enabled(mode: 2), true)
        XCTAssertNil(LidLogoLight.enabled(mode: 1))
        XCTAssertNil(LidLogoLight.enabled(mode: nil))
    }
}

extension MacActionsTests {
    func testLogoSliderHasLivePercentAndReportsChangesOnce() throws {
        XCTAssertTrue(QuickActionID.logoLight.interaction.hasContextMenu)
        XCTAssertFalse(QuickActionID.logoLight.isTimed)
        var changes: [Int] = []
        let menu = QuickActionContextMenu.logoMenu(
            title: "亮度", level: 30, unavailable: "不可用", onChange: { changes.append($0) })
        let view = try XCTUnwrap(menu.items.first?.view)
        let slider = try XCTUnwrap(view.subviews.compactMap { $0 as? NSSlider }.first)
        XCTAssertTrue(slider.isContinuous)
        XCTAssertEqual(slider.integerValue, 30)
        for level in [67.6, 68.2, 0, 100] {
            slider.doubleValue = level
            XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        }
        XCTAssertEqual(changes, [68, 0, 100])
        XCTAssertTrue(view.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "100%" })
    }

    func testUnsupportedLogoShowsDisabledItem() {
        let menu = QuickActionContextMenu.logoMenu(title: "亮度", level: nil, unavailable: "不可用") { _ in
            XCTFail("Unavailable hardware should not send a change")
        }
        XCTAssertEqual(menu.items.first?.title, "不可用")
        XCTAssertEqual(menu.items.first?.isEnabled, false)
    }
}
