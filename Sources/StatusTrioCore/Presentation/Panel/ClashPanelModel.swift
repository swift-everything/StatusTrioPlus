import AppKit
import Combine

enum ClashPage: Hashable {
    case home, group(String), connections, rules, providers
}

@MainActor
final class ClashPanelModel: ObservableObject {
    @Published private(set) var overview: ClashOverview?
    @Published private(set) var page: ClashPage = .home
    @Published private(set) var rules: [ClashRule] = []
    @Published private(set) var connections: [ClashConnection] = []
    @Published private(set) var providers: [ClashProvider] = []
    @Published private(set) var delays: [String: Int] = [:]
    @Published private(set) var testing = Set<String>()
    @Published private(set) var busy = false
    @Published private(set) var error: LocalizationKey?
    @Published private(set) var visible = false
    @Published var query = "" {
        didSet { if query != oldValue { offset = 0 } }
    }
    @Published var offset = 0
    private(set) var detail = false
    let client: ClashClient
    private var work: Task<Void, Never>?
    private var tests: Task<Void, Never>?
    private var generation = 0
    private let personal: Bool
    private var changing = false

    init(client: ClashClient = .init(),
         personal: Bool = ClashOverview.isPersonal) {
        self.client = client
        self.personal = personal
    }

    func setVisible(_ value: Bool) {
        guard personal, value != visible else { return }
        visible = value
        if value {
            refresh()
        } else {
            generation += 1
            work?.cancel()
            work = nil
            changing = false
            busy = false
            clearLists()
            overview = nil
            error = nil
            page = .home
        }
    }

    func setDetail(_ open: Bool) {
        guard detail != open else { return }
        detail = open
        if !open { go(.home) }
        else if visible && !busy { refresh() }
    }

    private func clearLists() {
        tests?.cancel()
        tests = nil
        testing = []
        delays = [:]
        rules = []
        connections = []
        providers = []
        query = ""
        offset = 0
    }

    func go(_ target: ClashPage) {
        switch target {
        case .home, .group:
            // A back action or direct group selection supersedes any pending read.
            if busy && !changing {
                work?.cancel()
                work = nil
                generation += 1
                busy = false
            }
            clearLists()
            page = target
            error = nil
            if visible && overview == nil && !changing { refresh() }
        case .rules, .connections, .providers:
            guard detail else { return }
            load(target)
        }
    }

    func refresh() {
        load(page)
    }

    private func load(_ target: ClashPage) {
        run(reading: target) { model in
            switch target {
            case .home, .group:
                let next = try await model.client.overview()
                try Task.checkCancellation()
                if model.overview != next { model.overview = next }
                if case .group(let name) = target, next.proxies[name]?.all == nil { model.go(.home) }
            case .rules:
                try model.present(await model.client.rules(), at: \.rules, on: target)
            case .connections:
                try model.present(await model.client.connections(), at: \.connections, on: target)
            case .providers:
                try model.present(await model.client.providers(), at: \.providers, on: target)
            }
        }
    }

    /// Publish the destination only when its first page is ready. An empty list
    /// between screens would make the panel collapse and immediately re-expand.
    private func present<Item>(_ items: [Item],
                               at path: ReferenceWritableKeyPath<ClashPanelModel, [Item]>,
                               on target: ClashPage) throws {
        try Task.checkCancellation()
        guard visible, detail else { return }
        if page != target { clearLists() }
        self[keyPath: path] = items
        offset = 0
        if page != target { page = target }
    }

    private func run(writing: Bool = false, reading: ClashPage? = nil,
                     operation: @escaping @MainActor (ClashPanelModel) async throws -> Void) {
        guard visible, !changing else { return }
        work?.cancel()
        generation += 1
        let ticket = generation
        changing = writing
        busy = true
        error = nil
        work = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer {
                if generation == ticket {
                    busy = false
                    changing = false
                    work = nil
                }
            }
            do { try await operation(self) }
            catch {
                guard !Task.isCancelled, generation == ticket else { return }
                if reading == .home { overview = nil }
                self.error = writing ? .clashFailed : .clashUnavailable
            }
        }
    }

    func setMode(_ mode: ClashMode) {
        guard let overview, mode != overview.mode else { return }
        apply(.mode(mode)) { $0.mode == mode }
    }

    func select(_ name: String, group: String) {
        guard let p = overview?.proxies[group], p.selectable, p.all?.contains(name) == true,
              p.now != name else { return }
        apply(.select(group, name)) { $0.proxies[group]?.now == name }
    }

    private func apply(_ request: ClashRequest, check: @escaping (ClashOverview) -> Bool) {
        guard detail, !busy else { return }
        run(writing: true) { model in
            _ = try await model.client.fetch(request)
            try Task.checkCancellation()
            let next = try await model.client.overview()
            try Task.checkCancellation()
            model.overview = next
            if !check(next) { model.error = .clashFailed }
        }
    }

    func disconnect(_ id: String) {
        guard detail, page == .connections, !busy, connections.contains(where: { $0.id == id }) else { return }
        run(writing: true) { model in
            _ = try await model.client.fetch(.disconnect(id))
            try Task.checkCancellation()
            model.connections.removeAll { $0.id == id }
            if model.offset >= model.connections.count { model.offset = 0 }
        }
    }

    func update(_ provider: ClashProvider) {
        guard detail, page == .providers, !busy,
              providers.contains(where: { $0.id == provider.id && $0.updatable }) else { return }
        run(writing: true) { model in
            _ = try await model.client.fetch(.update(provider.id))
            try Task.checkCancellation()
            let next = try await model.client.overview()
            let items = try await model.client.providers()
            try Task.checkCancellation()
            model.overview = next
            if model.page == .providers { model.providers = items }
        }
    }

    func testSummary(order: [String]) {
        guard let node = overview?.summaryNode(order: order) else { return }
        startTests([node])
    }

    func test(_ names: [String]) {
        guard detail else { return }
        startTests(names)
    }

    private func startTests(_ names: [String]) {
        guard visible, !busy, testing.isEmpty, let overview else { return }
        let eligible = names.filter { overview.proxies[$0]?.supportsDelay == true }
        guard !eligible.isEmpty else { return }
        testing = Set(eligible)
        let jobs = Array(testing)
        // Test individual entries so automatic groups keep their fixed choice.
        tests = Task { [weak self, client] in
            for start in stride(from: 0, to: jobs.count, by: 4) {
                guard !Task.isCancelled else { return }
                await withTaskGroup(of: (String, Int).self) { group in
                    for name in jobs[start..<min(start + 4, jobs.count)] {
                        group.addTask { (name, (try? await client.delay(name)) ?? 0) }
                    }
                    for await (name, value) in group {
                        guard !Task.isCancelled else { return }
                        self?.delays[name] = value
                        self?.testing.remove(name)
                    }
                }
            }
        }
    }

    func switchVerge(_ option: VergeControl, to desired: Bool) {
        guard detail, visible, !busy else { return }
        run(writing: true) { model in
            let current = try await model.client.overview()
            try Task.checkCancellation()
            guard option.value(current) != desired else { model.overview = current; return }
            let invoked = await VergeControl.invoke(option, desired: desired)
            try Task.checkCancellation()
            guard invoked else {
                model.error = .clashUseVerge
                return
            }
            for _ in 0..<6 {
                try await Task.sleep(for: .milliseconds(350))
                let state = try await model.client.overview()
                try Task.checkCancellation()
                model.overview = state
                if option.value(state) == desired { return }
            }
            model.error = .clashUseVerge
        }
    }
}
