import Foundation

/// 以 root 运行，由 launchd 按需拉起，空闲后自动退出（这样应用升级后总会用到新版本）。
final class HelperService: NSObject, HelperProtocol, NSXPCListenerDelegate {
    private let queue = DispatchQueue(label: "com.zhouwei.macpilot.helper.work")
    private var connections = 0 // 仅在 queue 上访问

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        queue.async { self.connections += 1 }
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in
            guard let self else { return }
            self.queue.async {
                self.connections -= 1
                self.scheduleExit()
            }
        }
        connection.resume()
        return true
    }

    func scheduleExit() {
        queue.asyncAfter(deadline: .now() + 20) {
            if self.connections == 0 { exit(0) }
        }
    }

    func perform(_ operation: String, service: String, servers: [String],
                 withReply reply: @escaping (Bool, String) -> Void) {
        queue.async {
            guard let op = DNSOperation(rawValue: operation) else {
                return reply(false, "不支持的操作")
            }
            do {
                let commands = try DNSCommands.build(op, service: service, servers: servers,
                                                     knownServices: CommandRunner.services())
                var failures: [String] = []
                for command in commands {
                    let result = CommandRunner.run(command)
                    if !result.ok {
                        failures.append("\(command[0]) 失败(\(result.status)) \(result.output)")
                    }
                }
                reply(failures.isEmpty, failures.joined(separator: "\n"))
            } catch {
                reply(false, error.localizedDescription)
            }
        }
    }
}

let service = HelperService()
let listener = NSXPCListener(machServiceName: HelperInfo.machService)
listener.setConnectionCodeSigningRequirement(HelperInfo.appRequirement)
listener.delegate = service
listener.resume()
service.scheduleExit()
dispatchMain()
