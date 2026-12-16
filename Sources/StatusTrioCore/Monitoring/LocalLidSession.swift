import Foundation
import PowerHelperProtocol

/// Only the personal build uses interactive administration. The signed app's
/// daemon and the power-mode / charging automation never use this path.
@MainActor
final class LocalLidSession: LidSleepBackend {
    static var supported: Bool {
        Bundle.main.bundleIdentifier == "com.lingsmbp.StatusTrio.dev.mac-actions"
            && !AppMetadata.includesPrivilegedHelper
    }

    enum Failure: Error { case cancelled, unavailable, external, unconfirmed }
    private let authorize: @MainActor (Int32) throws -> Void
    private let read: @Sendable () async throws -> Bool
    private var token: Process?
    private var lifetime: FileHandle?
    var hasToken: Bool { token?.isRunning == true }

    init(
        authorize: @escaping @MainActor (Int32) throws -> Void = LocalLidSession.begin,
        read: @escaping @Sendable () async throws -> Bool = LocalLidSession.readSystem
    ) {
        self.authorize = authorize
        self.read = read
    }

    nonisolated static func readSystem() async throws -> Bool {
        let result = await BoundedProcessInvocation.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/pmset"),
            arguments: ["-g"], timeout: .seconds(3)
        )
        guard case let .exited(data) = result,
              let state = DisableSleepCommand.parseSleepDisabled(
                fromPmsetOutput: String(decoding: data, as: UTF8.self)
              ) else { throw Failure.unconfirmed }
        return state
    }

    /// The only interpolated value is our freshly spawned child's numeric PID.
    /// No app files, environment paths, user text or credentials go to the shell.
    /// Recheck ownership *after* the prompt. The watcher has no command channel:
    /// EOF on the unprivileged child's pipe ends its one fixed operation.
    nonisolated static func command(pid: Int32) -> String {
        precondition(pid > 1)
        return [
            "/usr/bin/pmset -g | /usr/bin/grep -Eq '^[[:space:]]*SleepDisabled[[:space:]]+0[[:space:]]*$' || exit 42;",
            "/bin/kill -0 \(pid) || exit 43;",
            "(",
            "trap 'exit 0' HUP INT TERM;",
            "trap '/usr/bin/pmset -a disablesleep 0' EXIT;",
            "/usr/bin/pmset -a disablesleep 1 || exit 44;",
            "/usr/bin/caffeinate -i -w \(pid);",
            "exit 0",
            ") </dev/null >/dev/null 2>&1 &"
        ].joined(separator: " ")
    }

    private static func begin(pid: Int32) throws {
        try administer(command(pid: pid))
    }

    /// Only called by an explicit Off click for an app-owned session that
    /// survived an abnormal shutdown. No prompt during automatic cleanup.
    func restoreAfterInterruption() throws {
        try Self.administer("/usr/bin/pmset -a disablesleep 0")
    }

    private static func administer(_ command: String) throws {
        let source = "do shell script \"\(command)\" with administrator privileges"
        guard let script = NSAppleScript(source: source) else { throw Failure.unavailable }
        var error: NSDictionary?
        script.executeAndReturnError(&error)
        if let error {
            switch error[NSAppleScript.errorNumber] as? Int {
            case -128: throw Failure.cancelled
            case 42: throw Failure.external
            default: throw Failure.unavailable
            }
        }
    }

    func readDisableSleep() async throws -> Bool { try await read() }

    func release() {
        if let token, token.isRunning { token.terminate() }
        try? lifetime?.close()
        lifetime = nil
        token = nil
    }

    func setDisableSleep(_ enabled: Bool) async throws -> Bool {
        if !enabled {
            release()
            for delay in [80, 150, 300, 500] {
                try await Task.sleep(for: .milliseconds(delay))
                if try await !read() { return false }
            }
            throw Failure.unconfirmed
        }
        guard token == nil else { throw Failure.unavailable }
        let child = Process()
        let input = Pipe()
        // Do not leak the writer to the authorization subprocess: its very
        // purpose is to signal EOF to cat if the application crashes.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC) != -1 else {
            throw Failure.unavailable
        }
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = input
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw Failure.unavailable }
        token = child
        lifetime = input.fileHandleForWriting
        do {
            try authorize(child.processIdentifier)
            for delay in [150, 200, 350, 500] {
                try await Task.sleep(for: .milliseconds(delay))
                guard child.isRunning else { break }
                if try await read() { return true }
            }
            throw Failure.unconfirmed
        } catch {
            release()
            throw error
        }
    }
}
