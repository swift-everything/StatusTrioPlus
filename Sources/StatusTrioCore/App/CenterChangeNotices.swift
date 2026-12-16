import AppKit
import Combine

extension IconSceneState {
    func withNotice(_ content: CenterState) -> IconSceneState {
        .init(outerRing: outerRing, center: content, footer: footer, statusColors: statusColors,
              bluetoothIconColor: bluetoothIconColor, bottomIndicatorSource: bottomIndicatorSource)
    }
}

/// A sustained high reading should not keep pushing the normal icon out of view.
struct NoticeThreshold {
    let high: Double
    let low: Double
    private var above: Bool?

    init(high: Double, low: Double) {
        self.high = high
        self.low = low
    }

    mutating func crossed(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        let previous = above
        if above == nil || value >= high || value <= low { above = value >= high }
        return previous == false && above == true
    }
}

struct CenterChangeTracker {
    private var inputID: String?
    private var connected: Set<String>?
    private var last: StatusSnapshot?
    var power = NoticeThreshold(high: 30, low: 25)
    var cpu = NoticeThreshold(high: 80, low: 70)

    mutating func changedInput(_ id: String?) -> Bool {
        defer { inputID = id }
        return inputID != nil && id != nil && inputID != id
    }

    static func key(_ id: String) -> String {
        BluetoothDeviceIdentity.normalizedAddress(from: id) ?? id.lowercased()
    }

    mutating func connectedDevice(_ devices: [BluetoothDevice], ready: Bool,
                                  hidden: Set<String>) -> BluetoothDevice? {
        guard ready else { connected = nil; return nil }
        let candidates = devices.filter { $0.isConnected && !$0.isUnpairedGhost && !$0.isReadOverTheAir }
        let previous = connected
        connected = Set(candidates.map { Self.key($0.id) })
        guard let previous, previous != connected else { return nil }
        let ignored = Set(hidden.map { Self.key($0) })
        return candidates.first {
            let id = Self.key($0.id)
            return !previous.contains(id) && !ignored.contains(id)
        }
    }

    func stillConnected(_ id: String) -> Bool {
        connected?.contains(Self.key(id)) == true
    }

    mutating func statusChange(_ next: StatusSnapshot,
                               enabled: Set<ConnectionCenterSource>) -> ConnectionCenterSource? {
        defer { last = next }
        guard let old = last, old != .placeholder, next != .placeholder else { return nil }
        let a = old.battery, b = next.battery
        if a.isPresent && b.isPresent && a.rawPercentage != nil && b.rawPercentage != nil {
            if enabled.contains(.chargingStatus),
               a.isConnectedToPower != b.isConnectedToPower || a.isCharging != b.isCharging || a.isCharged != b.isCharged {
                return .chargingStatus
            }
        }
        if enabled.contains(.network), old.connection != .unknown, next.connection != .unknown,
           old.connection != next.connection || (next.connection == .wifi &&
            (old.wifi.state != next.wifi.state || (old.wifi.ssid != nil && next.wifi.ssid != nil && old.wifi.ssid != next.wifi.ssid))) {
            return .network
        }
        if enabled.contains(.batteryPercentage), a.isPresent, b.isPresent,
           a.rawPercentage != nil, b.rawPercentage != nil, a.percentage != b.percentage {
            return .batteryPercentage
        }
        return nil
    }
}

@MainActor
final class CenterChangeNotices {
    private var tracker = CenterChangeTracker()
    private var subscriptions = Set<AnyCancellable>()
    private var watts: AnyCancellable?
    private var cpu: AnyCancellable?
    private weak var store: SystemStatusStore?
    private weak var settings: SettingsStore?
    private var enabled = Set<ConnectionCenterSource>()
    private var update: ((CenterState?) -> Void)?
    private var expiry: Task<Void, Never>?
    private var deviceID: String?
    private(set) var active: ConnectionCenterSource?

    func start(settings: SettingsStore, store: SystemStatusStore, input: InputSourceController,
               presentation: IconPresentationViewModel) {
        stop()
        self.settings = settings
        self.store = store
        update = { [weak presentation] in presentation?.presentCenterNotice($0) }
        settings.$centerNoticeSources.removeDuplicates().sink { [weak self] in
            self?.configure($0)
        }.store(in: &subscriptions)
        settings.$connectionCenterSource.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.clear()
        }.store(in: &subscriptions)
        settings.$centerNoticeSeconds.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.clear()
        }.store(in: &subscriptions)
        settings.$connectionCenterCustomIcon.removeDuplicates().dropFirst().sink { [weak self] icon in
            guard let self, enabled.contains(.customIcon) else { return }
            guard let icon, let state = IconPresentationMapper.customCenterState(icon, scale: scale) else {
                if active == .customIcon { clear() }
                return
            }
            show(.customIcon, state)
        }.store(in: &subscriptions)
        input.$state.sink { [weak self] value in
            guard let self, tracker.changedInput(value.selectedID), enabled.contains(.inputSource),
                  let settings = self.settings,
                  let descriptor = value.iconDescriptor(markerStyle: settings.inputSourceMarkerStyle,
                                                        caseDisplay: settings.inputSourceCaseDisplay) else { return }
            show(.inputSource, IconPresentationMapper.inputSourceCenterState(descriptor.resolvedForDrawing(), scale: scale))
        }.store(in: &subscriptions)
        let bt = store.bluetoothDevices
        Publishers.CombineLatest3(bt.$devices, bt.$hasLoadedDevices, bt.$availability)
            .sink { [weak self] devices, loaded, status in
                guard let self, enabled.contains(.bluetoothDevice), let settings = self.settings else { return }
                let newDevice = tracker.connectedDevice(devices, ready: loaded && status == .available,
                                                        hidden: settings.hiddenBluetoothDeviceAddresses)
                if let deviceID, !tracker.stillConnected(deviceID) { clear() }
                guard let device = newDevice else { return }
                let name = BluetoothDeviceRowIcon.symbolName(for: device)
                let color: IconColorRole = settings.bluetoothAudioIconOptions.iconColor == .primary ? .primary : .bluetoothIcon
                show(.bluetoothDevice, .symbol(.init(source: .symbol(name: name, variableValue: nil,
                                                                      fallback: "dot.radiowaves.left.and.right"),
                                                     color: color, scale: scale)), device: device.id)
            }.store(in: &subscriptions)
        store.$snapshot.sink { [weak self] in self?.receive($0) }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                self?.clear()
                self?.tracker = .init()
            }.store(in: &subscriptions)
    }

    private var scale: Double { settings?.wifiSymbolScale ?? 1 }

    private func number(_ value: Int) -> CenterState {
        .text(.init(text: String(value), color: .primary, scale: scale))
    }

    private func receive(_ snapshot: StatusSnapshot) {
        guard let settings, let event = tracker.statusChange(snapshot, enabled: enabled) else { return }
        let b = snapshot.battery
        switch event {
        case .network:
            show(event, IconPresentationMapper.networkState(snapshot: snapshot, options: settings.connectionIconOptions))
        case .chargingStatus where b.isConnectedToPower:
            show(event, .symbol(.init(source: .primitive(b.isCharging ? .bolt : .plug), color: .primary, scale: scale)))
        case .chargingStatus, .batteryPercentage:
            show(event, number(b.percentage))
        default: break
        }
    }

    private func configure(_ sources: Set<ConnectionCenterSource>) {
        guard let store else { return }
        if let active, !sources.contains(active) { clear() }
        if sources.contains(.bluetoothDevice) != enabled.contains(.bluetoothDevice) {
            let bt = store.bluetoothDevices
            _ = tracker.connectedDevice(bt.devices, ready: bt.hasLoadedDevices && bt.availability == .available, hidden: [])
        }
        enabled = sources
        if sources.contains(.power), watts == nil {
            tracker.power = .init(high: 30, low: 25)
            store.powerSampling.begin(.centerNotice)
            watts = store.powerSampling.$systemPower.sink { [weak self] sample in
                guard let self, let sample, sample.isFresh(at: Date()), tracker.power.crossed(sample.watts) else { return }
                show(.power, number(Int(sample.watts.rounded())))
            }
        } else if !sources.contains(.power), watts != nil {
            watts = nil
            store.powerSampling.end(.centerNotice)
        }
        if sources.contains(.hardwareMetric), cpu == nil {
            tracker.cpu = .init(high: 80, low: 70)
            store.hardwareMetrics.begin(.centerNotice, metrics: [.cpuUsage])
            cpu = store.hardwareMetrics.observable.displayPublisher.sink { [weak self] snapshot in
                guard let self, snapshot.cpuUsage.isFresh(at: Date()), let value = snapshot.cpuUsage.value,
                      tracker.cpu.crossed(value) else { return }
                show(.hardwareMetric, number(Int(value.rounded())))
            }
        } else if !sources.contains(.hardwareMetric), cpu != nil {
            cpu = nil
            store.hardwareMetrics.end(.centerNotice)
        }
    }

    private func show(_ source: ConnectionCenterSource, _ state: CenterState, device: String? = nil) {
        guard let settings, enabled.contains(source) else { return }
        expiry?.cancel()
        deviceID = device
        active = source
        update?(state)
        let seconds = settings.centerNoticeSeconds
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    private func clear() {
        expiry?.cancel()
        expiry = nil
        deviceID = nil
        active = nil
        update?(nil)
    }

    func stop() {
        subscriptions.removeAll()
        configure([])
        clear()
        update = nil
        store = nil
        settings = nil
        tracker = .init()
    }
}
