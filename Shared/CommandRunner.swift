import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    var ok: Bool { status == 0 }
}

enum CommandRunner {
    /// 同步执行，请勿在主线程调用。超时后终止进程。
    static func run(_ command: [String], timeout: TimeInterval = 10) -> CommandResult {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return CommandResult(status: process.terminationStatus, output: text)
    }

    static func services() -> [String] {
        DNSCommands.parseServices(run([DNSCommands.networksetup, "-listallnetworkservices"]).output)
    }
}
