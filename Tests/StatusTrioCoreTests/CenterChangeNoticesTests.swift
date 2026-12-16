import XCTest
@testable import StatusTrioCore

@MainActor
final class CenterChangeNoticesTests: XCTestCase {
    func testConnectionBaselineReconnectAndHiddenDevices() {
        var tracker = CenterChangeTracker()
        let mouse = BluetoothDevice(id: "AA-BB-CC-DD-EE-FF", name: "Mouse", kind: .peripheral(.mouse), isConnected: true)
        let same = BluetoothDevice(id: "aa:bb:cc:dd:ee:ff", name: "Renamed", kind: .peripheral(.mouse), isConnected: true)
        let headset = BluetoothDevice(id: "Headset", name: "Headset", kind: .audio, isConnected: true)
        let idle = BluetoothDevice(id: "Speaker", name: "Speaker", kind: .audio, isConnected: false)
        let ghost = BluetoothDevice(id: "Ghost", name: "Ghost", kind: .audio, isConnected: true, isUnpairedGhost: true)
        XCTAssertNil(tracker.connectedDevice([], ready: false, hidden: []))
        XCTAssertNil(tracker.connectedDevice([mouse], ready: true, hidden: []))
        XCTAssertNil(tracker.connectedDevice([idle, same, ghost], ready: true, hidden: []))
        XCTAssertEqual(tracker.connectedDevice([mouse, headset], ready: true, hidden: []), headset)
        XCTAssertTrue(tracker.stillConnected(headset.id))
        XCTAssertNil(tracker.connectedDevice([mouse], ready: true, hidden: []))
        XCTAssertFalse(tracker.stillConnected(headset.id))
        XCTAssertEqual(tracker.connectedDevice([mouse, headset], ready: true, hidden: []), headset)
        XCTAssertNil(tracker.connectedDevice([], ready: true, hidden: []))
        XCTAssertNil(tracker.connectedDevice([mouse], ready: true, hidden: [same.id]))
        XCTAssertNil(tracker.connectedDevice([mouse], ready: true, hidden: []))
    }

    func testIgnoreSignalNoiseAndRouteNetworkBatteryAndChargingIndependently() {
        var tracker = CenterChangeTracker()
        let all = Set(ConnectionCenterSource.allCases)
        let base = PresentationFixtures.snapshot()
        XCTAssertNil(tracker.statusChange(.placeholder, enabled: all))
        XCTAssertNil(tracker.statusChange(base, enabled: all))
        XCTAssertNil(tracker.statusChange(PresentationFixtures.snapshot(rssi: -38, scalar: 0.9), enabled: all))
        let wired = StatusSnapshot(battery: base.battery, wifi: base.wifi, connection: .ethernet, volume: base.volume)
        XCTAssertEqual(tracker.statusChange(wired, enabled: all), .network)
        XCTAssertNil(tracker.statusChange(base, enabled: [.batteryPercentage]))
        let charging = StatusSnapshot(
            battery: .init(rawPercentage: 69, isPresent: true, isCharging: true,
                           isLowPowerMode: false, isConnectedToPower: true),
            wifi: base.wifi, connection: .wifi, volume: base.volume)
        XCTAssertEqual(tracker.statusChange(charging, enabled: all), .chargingStatus)
        XCTAssertEqual(tracker.statusChange(base, enabled: [.batteryPercentage]), .batteryPercentage)
        XCTAssertNil(tracker.statusChange(charging, enabled: []))
    }

    func testThresholdHysteresisAndNoInitialFlash() {
        var tracker = CenterChangeTracker()
        XCTAssertFalse(tracker.power.crossed(35))
        XCTAssertFalse(tracker.power.crossed(24))
        XCTAssertTrue(tracker.power.crossed(30))
        XCTAssertFalse(tracker.power.crossed(29))
        XCTAssertFalse(tracker.power.crossed(31))
        XCTAssertFalse(tracker.cpu.crossed(35))
        XCTAssertTrue(tracker.cpu.crossed(80))
        XCTAssertFalse(tracker.cpu.crossed(99))
        XCTAssertFalse(tracker.cpu.crossed(70))
        XCTAssertTrue(tracker.cpu.crossed(81))
    }

    func testAllOptionsTransferAndEmptySelectionPersists() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        settings.centerNoticeSources = Set(ConnectionCenterSource.allCases)
        settings.centerNoticeSeconds = 10
        settings.bluetoothVolumeColor = .personalBlue
        let exported = SettingsPreferenceCatalog.snapshot(settings)
        settings.centerNoticeSources = []
        settings.centerNoticeSeconds = 1
        settings.bluetoothVolumeColor = .automatic
        SettingsPreferenceCatalog.apply(exported, to: settings)
        let reopened = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(reopened.centerNoticeSeconds, 10)
        XCTAssertEqual(reopened.centerNoticeSources, Set(ConnectionCenterSource.allCases))
        XCTAssertFalse(reopened.bluetoothVolumeColor.isAutomatic)
        XCTAssertTrue(reopened.usesBluetoothAudioVolumeColor)
        reopened.centerNoticeSources = []
        reopened.bluetoothVolumeColor = .automatic
        let off = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertTrue(off.centerNoticeSources.isEmpty)
        XCTAssertFalse(off.usesBluetoothAudioVolumeColor)
    }

    func testTemporaryInputThenCustomRestoresLatestSceneAndCancelsWhenDisabled() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        settings.centerNoticeSeconds = 1
        settings.centerNoticeSources = [.inputSource, .customIcon]
        settings.connectionCenterSource = .network
        let store = SystemStatusStore(batteryMonitor: NoticeBattery(), wifiMonitor: NoticeWiFi(),
                                      volumeMonitor: NoticeVolume(), initialSnapshot: PresentationFixtures.snapshot())
        let reader = NoticeReader()
        let input = InputSourceController(reader: reader)
        let presentation = makeTestIconPresentation(store: store, settings: settings)
        let notices = CenterChangeNotices()
        presentation.start()
        notices.start(settings: settings, store: store, input: input, presentation: presentation)
        defer { notices.stop(); presentation.stop(); store.stop() }
        let baseline = presentation.output.scene
        input.refresh()
        XCTAssertNil(notices.active)
        reader.selected = "com.apple.inputmethod.SCIM.ITABC"
        input.refresh()
        XCTAssertEqual(notices.active, .inputSource)
        let descriptor = try XCTUnwrap(input.state.iconDescriptor(markerStyle: settings.inputSourceMarkerStyle))
        XCTAssertEqual(presentation.output.scene.center, IconPresentationMapper.inputSourceCenterState(
            descriptor.resolvedForDrawing(), scale: settings.wifiSymbolScale))
        XCTAssertEqual(presentation.output.scene.footer, baseline.footer)
        XCTAssertEqual(presentation.output.scene.outerRing, baseline.outerRing)
        try await Task.sleep(for: .milliseconds(550))
        settings.connectionCenterCustomIcon = MenuBarIconSpec(source: .character("K"))
        XCTAssertEqual(notices.active, .customIcon)
        try await Task.sleep(for: .milliseconds(620))
        XCTAssertEqual(notices.active, .customIcon)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(notices.active)
        XCTAssertEqual(presentation.output.scene, baseline)
        reader.selected = "com.apple.keylayout.ABC"
        input.refresh()
        XCTAssertEqual(notices.active, .inputSource)
        settings.centerNoticeSources.remove(.inputSource)
        XCTAssertNil(notices.active)
        XCTAssertEqual(presentation.output.scene, baseline)
        reader.selected = "com.apple.inputmethod.SCIM.ITABC"
        input.refresh()
        XCTAssertNil(notices.active)
    }
}

private final class NoticeReader: InputSourceReading {
    var selected = "com.apple.keylayout.ABC"
    func currentKeyboardInputSourceID() -> String? { selected }
    func keyboardInputSources() -> [RawInputSource] {
        [RawInputSource(id: selected, localizedName: "Test", languages: [selected.hasSuffix("ABC") ? "en" : "zh-Hans"],
                        iconImageURL: nil, isEnabled: true, isSelectCapable: true)]
    }
}
@MainActor
private final class NoticeBattery: BatteryMonitoring {
    let updates = AsyncStream<BatteryStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
private final class NoticeWiFi: WiFiMonitoring {
    let updates = AsyncStream<WiFiStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
}

@MainActor
private final class NoticeVolume: VolumeMonitoring {
    let updates = AsyncStream<VolumeStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}
