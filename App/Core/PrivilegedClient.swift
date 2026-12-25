import Foundation
import Security
import ServiceManagement

enum PrivilegedError: LocalizedError {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return "已取消授权"
        case .failed(let message): return message
        }
    }
}

/// 助手已批准时走 XPC（免密码），否则退回系统授权弹窗。
enum PrivilegedClient {
    static var daemon: SMAppService { SMAppService.daemon(plistName: HelperInfo.plistName) }
    static var isEnabled: Bool { isTrustedBuild && daemon.status == .enabled }

    /// 助手只接受开发者证书签名的应用；临时签名的构建只能走系统授权弹窗。
    static let isTrustedBuild: Bool = {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess,
              SecRequirementCreateWithString(HelperInfo.appRequirement as CFString, [], &requirement) == errSecSuccess,
              let code, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }()

    static func perform(_ op: DNSOperation, service: String, servers: [String]) async throws {
        if isEnabled {
            try await viaHelper(op, service: service, servers: servers)
        } else {
            try await viaPrompt(op, service: service, servers: servers)
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
        func finish(_ result: Result<Void, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }

    private static func viaHelper(_ op: DNSOperation, service: String, servers: [String]) async throws {
        let connection = NSXPCConnection(machServiceName: HelperInfo.machService, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.setCodeSigningRequirement(HelperInfo.helperRequirement)
        defer { connection.invalidate() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once(continuation)
            let lost = PrivilegedError.failed("无法连接特权助手，请在设置中重新安装")
            connection.invalidationHandler = { once.finish(.failure(lost)) }
            connection.interruptionHandler = { once.finish(.failure(lost)) }
            connection.resume()
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                once.finish(.failure(PrivilegedError.failed("助手通信失败：\(error.localizedDescription)")))
            } as? HelperProtocol
            guard let proxy else { return once.finish(.failure(lost)) }
            proxy.perform(op.rawValue, service: service, servers: servers) { ok, message in
                once.finish(ok ? .success(()) : .failure(PrivilegedError.failed(message)))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                once.finish(.failure(PrivilegedError.failed("助手响应超时")))
            }
        }
    }

    private static func viaPrompt(_ op: DNSOperation, service: String, servers: [String]) async throws {
        try await Task.detached {
            let commands = try DNSCommands.build(op, service: service, servers: servers,
                                                 knownServices: CommandRunner.services())
            // 脚本作为参数传入，不拼接进 AppleScript 源码
            let source = "on run argv\ndo shell script (item 1 of argv) with prompt \"MacPilot 需要修改 DNS 设置。\" with administrator privileges\nend run"
            let result = CommandRunner.run(
                ["/usr/bin/osascript", "-e", source, DNSCommands.shellScript(commands)], timeout: 180)
            if !result.ok {
                throw result.output.contains("-128")
                    ? PrivilegedError.cancelled : PrivilegedError.failed(result.output)
            }
        }.value
    }
}
