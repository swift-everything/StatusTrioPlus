import Darwin
import Foundation

enum ClashMode: String, CaseIterable, Codable, Sendable {
    case rule, global, direct
}

struct ClashProxy: Decodable, Sendable, Equatable {
    struct Sample: Decodable, Sendable, Equatable { let delay: Int }
    let type: String
    let all: [String]?
    let now: String?
    let history: [Sample]?
    let hidden: Bool?
    var selectable: Bool { type == "Selector" }
    var delay: Int? { history?.last?.delay }
    var supportsDelay: Bool { !["Reject", "RejectDrop", "Pass", "Dns", "Compatible"].contains(type) }
}

struct ClashOverview: Sendable, Equatable {
    var mode: ClashMode
    var tun: Bool
    var systemProxy: Bool
    var port: Int
    var proxies: [String: ClashProxy]

    static var isPersonal: Bool {
        Bundle.main.bundleIdentifier == "com.lingsmbp.StatusTrio.dev.personal-actions"
    }

    var groups: [String] {
        let names = proxies.keys.filter { $0 != "GLOBAL" && proxies[$0]?.all != nil && proxies[$0]?.hidden != true }
        let order = proxies["GLOBAL"]?.all ?? []
        let ranks = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let sorted = names.sorted {
            let l = ranks[$0] ?? Int.max, r = ranks[$1] ?? Int.max
            return l == r ? $0 < $1 : l < r
        }
        return (mode == .global && proxies["GLOBAL"] != nil ? ["GLOBAL"] : []) + sorted
    }

    /// Only the groups in the current profile are available for reordering.
    /// GLOBAL is the core's mode-specific selector, outside the profile order.
    func orderedGroups(_ preference: [String]) -> [String] {
        let available = groups.filter { $0 != "GLOBAL" }
        var remaining = Set(available)
        var ordered = preference.filter { remaining.remove($0) != nil }
        if ordered.isEmpty, let manual = available.first(where: {
            proxies[$0]?.selectable == true && ($0 == "手动选择" || $0.hasSuffix(" 手动选择") || $0 == "手動選擇")
        }) ?? available.first(where: { proxies[$0]?.selectable == true }) {
            ordered.append(manual)
            remaining.remove(manual)
        }
        return ordered + available.filter { remaining.contains($0) }
    }

    func visibleGroups(order: [String], limit: Int) -> [String] {
        let pinned = mode == .global && proxies["GLOBAL"] != nil ? ["GLOBAL"] : []
        return Array((pinned + orderedGroups(order)).prefix(max(1, limit)))
    }

    /// The summary follows the first visible group's selected leaf.
    func summaryNode(order: [String]) -> String? {
        guard systemProxy || tun, mode != .direct,
              let group = visibleGroups(order: order, limit: 1).first else { return nil }
        return selection(in: group)
    }

    func selection(in group: String? = nil) -> String? {
        guard var name = group ?? groups.first(where: { proxies[$0]?.selectable == true }) else { return nil }
        var seen = Set<String>()
        while let next = proxies[name]?.now, !next.isEmpty {
            guard seen.insert(name).inserted else { return nil }
            name = next
        }
        return name
    }
}

struct ClashRate: Decodable, Equatable, Sendable {
    let up: Int64
    let down: Int64
}

struct ClashRule: Decodable, Sendable, Identifiable {
    let index: Int
    let type: String
    let payload: String
    let proxy: String
    var id: Int { index }
}

struct ClashConnection: Decodable, Identifiable, Sendable {
    struct Metadata: Decodable, Sendable {
        let host: String?
        let destinationIP: String?
        let destinationPort: String?
        let process: String?
    }
    let id: String
    let metadata: Metadata
    let chains: [String]?
    var destination: String {
        if let host = metadata.host, !host.isEmpty { return host }
        return metadata.destinationIP ?? "—"
    }
}

struct ClashProvider: Identifiable, Sendable {
    let id: String
    let kind: String
    let count: Int
    var updatable: Bool { kind == "HTTP" || kind == "File" }
}

enum ClashRequest: Sendable {
    case config, proxies, traffic, rules, connections, providers
    case mode(ClashMode), select(String, String), delay(String), disconnect(String), update(String)

    enum Failure: Error { case offline, invalid, refused }

    private func segment(_ name: String) throws -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count < 2048,
              let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) else { throw Failure.invalid }
        return encoded
    }

    var timeout: Int {
        switch self {
        case .delay: 7
        case .update: 20
        default: 3
        }
    }

    func message() throws -> Data {
        let method: String
        let path: String
        var json: [String: String]?
        switch self {
        case .config: (method, path) = ("GET", "/configs")
        case .proxies: (method, path) = ("GET", "/proxies")
        case .rules: (method, path) = ("GET", "/rules")
        case .connections: (method, path) = ("GET", "/connections")
        case .providers: (method, path) = ("GET", "/providers/proxies")
        case .traffic: (method, path) = ("GET", "/traffic")
        case .mode(let mode):
            (method, path) = ("PATCH", "/configs")
            json = ["mode": mode.rawValue]
        case .select(let group, let target):
            (method, path) = ("PUT", "/proxies/\(try segment(group))")
            json = ["name": target]
        case .delay(let name):
            method = "GET"
            path = "/proxies/\(try segment(name))/delay?timeout=4500&url=https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204"
        case .disconnect(let id):
            guard UUID(uuidString: id) != nil else { throw Failure.invalid }
            (method, path) = ("DELETE", "/connections/\(id)")
        case .update(let name):
            (method, path) = ("PUT", "/providers/proxies/\(try segment(name))")
        }
        let body = try json.map { try JSONEncoder().encode($0) } ?? Data()
        // Go's HTTP/1.0 close framing avoids chunk headers on large rule lists.
        var data = Data("\(method) \(path) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

/// The same account-private service socket used for TUN attribution. No
/// controller TCP port, API key, shell command or profile file is needed.
enum ClashSocket {
    static var path: String { "/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock" }

    static func fetch(_ request: ClashRequest) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try exchange(request) })
            }
        }
    }

    private static func exchange(_ request: ClashRequest) throws -> Data {
        typealias Failure = ClashRequest.Failure
        var info = stat()
        guard lstat(path, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFSOCK, (info.st_mode & 0o077) == 0 else { throw Failure.offline }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.offline }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.invalid }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        var flag: Int32 = 1
        var timeout = timeval(tv_sec: request.timeout, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout.size(ofValue: flag))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0
        else { throw Failure.offline }
        let connected = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw Failure.offline }
        let message = try request.message()
        try message.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let n = send(fd, bytes.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
                guard n > 0 else { throw Failure.offline }
                sent += n
            }
        }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 32_768)
        let deadline = ContinuousClock.now.advanced(by: .seconds(request.timeout))
        while ContinuousClock.now < deadline {
            let n = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            guard n >= 0 else { throw Failure.offline }
            if n == 0 { return try body(response) }
            response.append(contentsOf: buffer.prefix(n))
            guard response.count <= 16 * 1024 * 1024 else { throw Failure.invalid }
            if case .traffic = request, let split = response.range(of: Data("\r\n\r\n".utf8)),
               let end = response[split.upperBound...].firstIndex(of: 10) {
                return try body(response.prefix(end))
            }
        }
        throw Failure.offline
    }

    static func body(_ raw: Data) throws -> Data {
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)),
              let header = String(data: raw[..<split.lowerBound], encoding: .utf8),
              let status = header.split(separator: " ").dropFirst().first.flatMap({ Int($0) }),
              (200...299).contains(status) else { throw ClashRequest.Failure.refused }
        return raw.subdata(in: split.upperBound..<raw.count)
    }
}

struct ClashClient: Sendable {
    var fetch: @Sendable (ClashRequest) async throws -> Data = { try await ClashSocket.fetch($0) }
    private func read<T: Decodable & Sendable>(_ request: ClashRequest) async throws -> T {
        let data = try await fetch(request)
        try Task.checkCancellation()
        return try JSONDecoder().decode(T.self, from: data)
    }

    func overview() async throws -> ClashOverview {
        struct Config: Decodable {
            struct Tun: Decodable { var enable: Bool }
            let mode: ClashMode
            let tun: Tun
            let port: Int
            enum CodingKeys: String, CodingKey { case mode, tun, port = "mixed-port" }
        }
        struct List: Decodable { let proxies: [String: ClashProxy] }
        async let config: Config = read(.config)
        async let list: List = read(.proxies)
        let (c, p) = try await (config, list)
        let proxy = SystemVPNProxyReader().readProxy()
        let matches = proxy?.port == c.port && ["127.0.0.1", "localhost", "::1"].contains(proxy?.host ?? "")
        return ClashOverview(mode: c.mode, tun: c.tun.enable, systemProxy: matches, port: c.port, proxies: p.proxies)
    }

    func traffic() async throws -> ClashRate { try await read(.traffic) }
    func connections() async throws -> [ClashConnection] {
        struct List: Decodable { let connections: [ClashConnection]? }
        let list: List = try await read(.connections)
        return list.connections ?? []
    }
    func rules() async throws -> [ClashRule] {
        struct List: Decodable { let rules: [ClashRule] }
        let list: List = try await read(.rules)
        return list.rules
    }
    func providers() async throws -> [ClashProvider] {
        struct List: Decodable {
            struct Item: Decodable {
                struct Entry: Decodable {}
                let vehicleType: String
                let proxies: [Entry]?
            }
            let providers: [String: Item]
        }
        let list: List = try await read(.providers)
        return list.providers.map { ClashProvider(id: $0.key, kind: $0.value.vehicleType, count: $0.value.proxies?.count ?? 0) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    func delay(_ name: String) async throws -> Int {
        struct Reply: Decodable { let delay: Int }
        let reply: Reply = try await read(.delay(name))
        return reply.delay
    }
}
