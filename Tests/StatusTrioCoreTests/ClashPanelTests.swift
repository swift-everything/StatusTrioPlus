import Foundation
import XCTest
@testable import StatusTrioCore

private actor FakeClash {
    static let id = "C37509DE-F282-4BCC-BCC6-CD31C9A76340"
    private var mode = "rule"
    private var selected = "A"
    private(set) var writes: [String] = []
    private(set) var tested: [String] = []
    private var active = 0
    private(set) var maximum = 0
    private(set) var reads = 0
    private let ignoreChanges: Bool

    init(ignoreChanges: Bool = false) { self.ignoreChanges = ignoreChanges }

    func reply(_ request: ClashRequest) async throws -> Data {
        reads += 1
        switch request {
        case .config:
            return Data(#"{"mode":"\#(mode)","mixed-port":7897,"tun":{"enable":false}}"#.utf8)
        case .proxies:
            let nodes = (0..<12).map { "node-\($0)" }
            var proxies: [String: Any] = [
                "GLOBAL": ["type":"Selector","now":"Main","all":["Main","Auto","Private"]],
                "Main": ["type":"Selector","now":selected,"all":["A","Auto"] + nodes],
                "Auto": ["type":"URLTest","now":"B","all":["A","B"]],
                "Private": ["type":"Selector","hidden":true,"all":["A"]],
                "A": ["type":"Direct","history":[["delay":35]]],
                "B": ["type":"Direct"]
            ]
            for node in nodes { proxies[node] = ["type":"Direct"] }
            return try JSONSerialization.data(withJSONObject: ["proxies":proxies])
        case .select(let group, let name):
            writes.append("\(group)>\(name)")
            if !ignoreChanges { selected = name }
        case .mode(let new):
            writes.append(new.rawValue)
            if !ignoreChanges { mode = new.rawValue }
        case .delay(let name):
            tested.append(name)
            active += 1
            maximum = max(active, maximum)
            defer { active -= 1 }
            try await Task.sleep(for: .milliseconds(20))
            return Data(#"{"delay":65}"#.utf8)
        case .traffic: return Data(#"{"up":10,"down":20}"#.utf8)
        case .connections:
            return Data(#"{"connections":[{"id":"\#(Self.id)","metadata":{"host":"example.test","destinationPort":"443"},"chains":["A"]}]}"#.utf8)
        case .rules:
            return Data(#"{"rules":[{"index":0,"type":"DomainSuffix","payload":"example.test","proxy":"Main"}]}"#.utf8)
        case .providers:
            return Data(#"{"providers":{"Frozen":{"vehicleType":"Compatible","proxies":[{}]},"External":{"vehicleType":"HTTP","proxies":[]}}}"#.utf8)
        case .disconnect(let id): writes.append(id)
        case .update(let provider): writes.append(provider)
        }
        return Data()
    }
}

@MainActor
final class ClashPanelTests: XCTestCase {
    private func settle(_ model: ClashPanelModel) async throws {
        for _ in 0..<250 {
            if !model.busy && model.testing.isEmpty { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for local fixture")
    }

    private func make(_ stub: FakeClash) -> ClashPanelModel {
        let model = ClashPanelModel(client: ClashClient(fetch: { try await stub.reply($0) }), personal: true)
        model.setVisible(true)
        model.setDetail(true)
        return model
    }

    func testRouteOpensAlongsideAndCanReturnToSummary() {
        let fixture = PanelStoreFixture()
        fixture.settings.setPopupSection(.vpn, enabled: true)
        let panel = fixture.makePanel()
        defer { panel.stop(); fixture.store.stop() }
        panel.setDetailPresentation(.alongside)
        panel.showClashPage()
        XCTAssertEqual(panel.route, .clash)
        XCTAssertTrue(panel.isSummaryVisible)
        XCTAssertTrue(panel.clash.detail)
        panel.showClashPage()
        XCTAssertEqual(panel.route, .summary)
        XCTAssertFalse(panel.clash.detail)
        fixture.settings.setPopupSection(.vpn, enabled: false)
        panel.showClashPage()
        XCTAssertEqual(panel.route, .summary)
    }

    func testOriginFormEscapingAndStatusHandling() throws {
        let target = "X\"✓\n"
        let bytes = try ClashRequest.select("中 /#?\r\n", target).message()
        let split = try XCTUnwrap(bytes.range(of: Data("\r\n\r\n".utf8)))
        let header = String(decoding: bytes[..<split.lowerBound], as: UTF8.self)
        XCTAssertTrue(header.hasPrefix("PUT /proxies/%E4%B8%AD%20%2F%23%3F%0D%0A HTTP/1.0\r\n"))
        let body = bytes.subdata(in: split.upperBound..<bytes.count)
        XCTAssertEqual(try JSONDecoder().decode([String:String].self, from: body), ["name":target])
        XCTAssertTrue(header.contains("Content-Length: \(body.count)"))
        XCTAssertThrowsError(try ClashRequest.update("..").message())
        XCTAssertThrowsError(try ClashRequest.disconnect("").message())
        XCTAssertThrowsError(try ClashSocket.body(Data("HTTP/1.0 404 Not Found\r\n\r\n{}".utf8)))
        XCTAssertEqual(try ClashSocket.body(Data("HTTP/1.0 204 No Content\r\n\r\n".utf8)), Data())
        let mode = String(decoding: try ClashRequest.mode(.direct).message(), as: UTF8.self)
        XCTAssertTrue(mode.hasPrefix("PATCH /configs HTTP/1.0"))
        XCTAssertTrue(mode.hasSuffix(#"{"mode":"direct"}"#))
    }

    func testSelectionAndModeAreReadBackAndNeverChangeAutomaticGroups() async throws {
        let stub = FakeClash()
        let model = make(stub)
        defer { model.setVisible(false) }
        try await settle(model)
        XCTAssertEqual(model.overview?.groups, ["Main", "Auto"])
        XCTAssertEqual(model.overview?.selection(), "A")
        model.setMode(.global)
        try await settle(model)
        XCTAssertEqual(model.overview?.mode, .global)
        XCTAssertEqual(model.overview?.groups.first, "GLOBAL")
        model.go(.group("Main"))
        model.select("B", group: "Auto")
        model.select("Unknown", group: "Main")
        model.select("Auto", group: "Main")
        try await settle(model)
        XCTAssertEqual(model.overview?.selection(in: "Main"), "B")
        let writes = await stub.writes
        XCTAssertEqual(writes, ["global","Main>Auto"])
    }

    func testNoFalseSuccessAndNoWritesFromHiddenPanel() async throws {
        let stub = FakeClash(ignoreChanges: true)
        let model = make(stub)
        try await settle(model)
        model.setMode(.direct)
        try await settle(model)
        XCTAssertEqual(model.overview?.mode, .rule)
        XCTAssertEqual(model.error, .clashFailed)
        model.setVisible(false)
        model.setMode(.global)
        model.select("Auto", group: "Main")
        let writes = await stub.writes
        XCTAssertEqual(writes, ["direct"])
        XCTAssertNil(model.overview)
        let official = ClashPanelModel(client: .init(fetch: { try await stub.reply($0) }), personal: false)
        official.setVisible(true)
        XCTAssertFalse(official.visible)
    }

    func testListNavigationWaitsForDataAndRefreshKeepsVisibleRows() async throws {
        let model = make(FakeClash())
        defer { model.setVisible(false) }
        try await settle(model)
        for destination in [ClashPage.connections, .rules, .providers] {
            model.go(destination)
            XCTAssertEqual(model.page, .home)
            XCTAssertTrue(model.busy)
            try await settle(model)
            XCTAssertEqual(model.page, destination)
            model.refresh()
            XCTAssertEqual(model.page, destination)
            XCTAssertFalse(model.connections.isEmpty && model.rules.isEmpty && model.providers.isEmpty)
            try await settle(model)
            model.go(.home)
            XCTAssertTrue(model.connections.isEmpty && model.rules.isEmpty && model.providers.isEmpty)
        }
    }

    func testRapidNavigationAndClosingDiscardPendingPages() async throws {
        let stub = FakeClash()
        let model = ClashPanelModel(client: .init(fetch: { request in
            if case .connections = request { try? await Task.sleep(for: .milliseconds(100)) }
            return try await stub.reply(request)
        }), personal: true)
        model.setVisible(true)
        model.setDetail(true)
        try await settle(model)
        model.go(.connections)
        await Task.yield()
        model.go(.home)
        XCTAssertFalse(model.busy)
        model.go(.rules)
        try await settle(model)
        XCTAssertEqual(model.page, .rules)
        XCTAssertTrue(model.connections.isEmpty)
        model.go(.home)
        model.go(.connections)
        model.go(.group("Main"))
        try await settle(model)
        XCTAssertEqual(model.page, .group("Main"))
        model.go(.home)
        model.go(.providers)
        model.setDetail(false)
        try await settle(model)
        XCTAssertEqual(model.page, .home)
        XCTAssertTrue(model.providers.isEmpty)
        model.setDetail(true)
        try await settle(model)
        model.go(.connections)
        model.setVisible(false)
        await Task.yield()
        XCTAssertEqual(model.page, .home)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.overview)
    }

    func testFailedSubmenuReadKeepsHomeAvailable() async throws {
        let stub = FakeClash()
        let model = ClashPanelModel(client: .init(fetch: { request in
            if case .rules = request { throw URLError(.timedOut) }
            return try await stub.reply(request)
        }), personal: true)
        model.setVisible(true)
        model.setDetail(true)
        defer { model.setVisible(false) }
        try await settle(model)
        model.go(.rules)
        try await settle(model)
        XCTAssertEqual(model.error, .clashUnavailable)
        XCTAssertEqual(model.page, .home)
        XCTAssertNotNil(model.overview)
        model.go(.providers)
        try await settle(model)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.page, .providers)
    }

    func testConnectionsRulesProvidersAndCleanup() async throws {
        let stub = FakeClash()
        let model = make(stub)
        try await settle(model)
        model.go(.rules)
        try await settle(model)
        XCTAssertEqual(model.rules.first?.payload, "example.test")
        model.offset = 10
        model.query = "test"
        XCTAssertEqual(model.offset, 0)
        model.go(.providers)
        try await settle(model)
        XCTAssertTrue(model.rules.isEmpty)
        XCTAssertTrue(model.query.isEmpty)
        let frozen = try XCTUnwrap(model.providers.first { $0.id == "Frozen" })
        XCTAssertFalse(frozen.updatable)
        model.update(frozen)
        model.update(try XCTUnwrap(model.providers.first { $0.id == "External" }))
        try await settle(model)
        model.go(.connections)
        try await settle(model)
        XCTAssertEqual(model.connections.first?.destination, "example.test")
        model.disconnect(UUID().uuidString)
        model.disconnect(FakeClash.id)
        try await settle(model)
        XCTAssertTrue(model.connections.isEmpty)
        let writes = await stub.writes
        XCTAssertEqual(writes, ["External", FakeClash.id])
        model.setVisible(false)
        XCTAssertTrue(model.providers.isEmpty)
        XCTAssertTrue(model.connections.isEmpty)
    }

    func testSummaryMeasuresOnlyDisplayedLeafWithoutNavigatingOrWriting() async throws {
        let stub = FakeClash()
        let model = ClashPanelModel(client: .init(fetch: { request in
            if case .config = request {
                return Data(#"{"mode":"rule","mixed-port":7897,"tun":{"enable":true}}"#.utf8)
            }
            return try await stub.reply(request)
        }), personal: true)
        model.setVisible(true)
        try await settle(model)
        model.test(["Main", "A"])
        XCTAssertTrue(model.testing.isEmpty)
        model.testSummary(order: ["Auto"])
        model.testSummary(order: ["Auto"])
        XCTAssertEqual(model.testing, ["B"])
        try await settle(model)
        XCTAssertEqual(model.delays, ["B": 65])
        XCTAssertFalse(model.detail)
        XCTAssertEqual(model.page, .home)
        let targets = await stub.tested
        let writes = await stub.writes
        XCTAssertEqual(targets, ["B"])
        XCTAssertTrue(writes.isEmpty)
        model.testSummary(order: [])
        model.setVisible(false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.delays.isEmpty)
        XCTAssertTrue(model.testing.isEmpty)
    }

    func testSummaryTimeoutReplacesOldDelayAndCanRetry() async throws {
        let stub = FakeClash()
        let client = ClashClient(fetch: { request in
            switch request {
            case .config: return Data(#"{"mode":"rule","mixed-port":7897,"tun":{"enable":true}}"#.utf8)
            case .delay where await stub.tested.isEmpty:
                _ = try await stub.reply(request)
                throw URLError(.timedOut)
            default: return try await stub.reply(request)
            }
        })
        let model = ClashPanelModel(client: client, personal: true)
        model.setVisible(true)
        defer { model.setVisible(false) }
        try await settle(model)
        var info = try XCTUnwrap(model.overview)
        XCTAssertEqual(info.proxies["A"]?.delay, 35)
        model.testSummary(order: [])
        try await settle(model)
        XCTAssertEqual(model.delays["A"], 0)
        model.testSummary(order: [])
        try await settle(model)
        XCTAssertEqual(model.delays["A"], 65)
        info.mode = .direct
        XCTAssertNil(info.summaryNode(order: []))
        info.mode = .rule
        info.tun = false
        info.systemProxy = false
        XCTAssertNil(info.summaryNode(order: []))
    }

    func testLatencyWorkIsBoundedAndCancelledOnClose() async throws {
        let stub = FakeClash()
        let model = make(stub)
        try await settle(model)
        let names = (0..<12).map { "node-\($0)" }
        model.test(names)
        try await settle(model)
        let peak = await stub.maximum
        XCTAssertLessThanOrEqual(peak, 4)
        XCTAssertEqual(model.delays.count, names.count)
        model.test(names)
        model.setVisible(false)
        try await Task.sleep(for: .milliseconds(75))
        XCTAssertTrue(model.delays.isEmpty)
        XCTAssertTrue(model.testing.isEmpty)
        let writes = await stub.writes
        XCTAssertTrue(writes.isEmpty)
    }
    func testCompactGroupsRespectOrderAndModeWithoutRewritingTheProfile() async throws {
        let stub = FakeClash()
        var info = try await ClashClient(fetch: { try await stub.reply($0) }).overview()
        info.proxies["手动选择"] = info.proxies["Main"]
        XCTAssertEqual(info.visibleGroups(order: [], limit: 1), ["手动选择"])
        XCTAssertEqual(info.visibleGroups(order: ["Old"], limit: 1), ["手动选择"])
        XCTAssertEqual(info.visibleGroups(order: ["Auto", "Auto", "Private"], limit: 2), ["Auto", "Main"])
        XCTAssertEqual(info.visibleGroups(order: ["手动选择"], limit: 8), ["手动选择", "Main", "Auto"])
        info.mode = .global
        XCTAssertEqual(info.visibleGroups(order: ["Auto"], limit: 1), ["GLOBAL"])
        XCTAssertEqual(info.visibleGroups(order: ["Auto"], limit: 2), ["GLOBAL", "Auto"])
        XCTAssertEqual(info.orderedGroups(["Auto"]), ["Auto", "Main", "手动选择"])
        info.mode = .rule
        XCTAssertEqual(info.visibleGroups(order: ["Auto"], limit: 1), ["Auto"])
        let writes = await stub.writes
        XCTAssertTrue(writes.isEmpty)
    }

    func testCompactGroupSettingsPersistOnlyLocalNamesAndExportTheLimit() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(settings.clashGroupLimit, 1)
        XCTAssertTrue(settings.clashGroupOrder.isEmpty)
        settings.moveClashGroups(["A","B","C"], from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(settings.clashGroupOrder, ["C","A","B"])
        settings.moveClashGroups(settings.clashGroupOrder, from: IndexSet(integer: 1), to: 3)
        settings.moveClashGroups(settings.clashGroupOrder, from: IndexSet(integer: 3), to: 0)
        settings.clashGroupLimit = 0
        XCTAssertEqual(settings.clashGroupLimit, 1)
        settings.clashGroupLimit = 3
        let restored = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        XCTAssertEqual(restored.clashGroupOrder, ["C","B","A"])
        XCTAssertEqual(restored.clashGroupLimit, 3)
        let snapshot = SettingsPreferenceCatalog.snapshot(restored)
        XCTAssertNotNil(snapshot["clashGroupLimit"])
        XCTAssertNil(snapshot["clashGroupOrder"])
    }
}
