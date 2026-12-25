import XCTest

final class MacPilotTests: XCTestCase {
    private let services = ["Wi-Fi", "USB 10/100/1000 LAN"]

    func testRepairMatchesOriginalCommands() throws {
        let lines = try DNSCommands.build(.repair, service: "Wi-Fi", servers: ["192.168.220.2"],
                                          knownServices: services).map { $0.joined(separator: " ") }
        let flush = ["/usr/bin/dscacheutil -flushcache", "/usr/bin/killall -HUP mDNSResponder"]
        XCTAssertEqual(lines, ["/usr/sbin/networksetup -setdnsservers Wi-Fi 192.168.220.2"] + flush
                       + ["/usr/sbin/networksetup -setdnsservers Wi-Fi empty"] + flush)
    }

    func testRejectsBadInput() {
        for server in ["1.1.1.1; rm -rf /", "empty", "-x", "999.1.1.1", ""] {
            XCTAssertThrowsError(try DNSCommands.build(.set, service: "Wi-Fi", servers: [server],
                                                       knownServices: services), server)
        }
        XCTAssertThrowsError(try DNSCommands.build(.set, service: "Wi-Fi", servers: [], knownServices: services))
        XCTAssertThrowsError(try DNSCommands.build(.reset, service: "Nope", servers: [], knownServices: services))
    }

    func testShellScriptSurvivesQuotesAndReportsFailure() {
        let ok = CommandRunner.run(["/bin/sh", "-c", DNSCommands.shellScript([["/bin/echo", "a'b $HOME"]])])
        XCTAssertEqual(ok.output, "a'b $HOME")
        XCTAssertTrue(ok.ok)
        let bad = CommandRunner.run(["/bin/sh", "-c", DNSCommands.shellScript([["/usr/bin/false"], ["/bin/echo", "后续"]])])
        XCTAssertFalse(bad.ok)
        XCTAssertEqual(bad.output, "后续")
    }

    func testRunnerTimesOut() {
        let start = Date()
        XCTAssertFalse(CommandRunner.run(["/bin/sleep", "10"], timeout: 0.5).ok)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testParsers() {
        XCTAssertEqual(DNSCommands.parseServices("An asterisk (*) denotes\nWi-Fi\n*Off\nUSB LAN"), ["Wi-Fi", "USB LAN"])
        XCTAssertEqual(Parsers.dig("www.a.shifen.com.\n180.101.49.44\n;; timed out"), ["180.101.49.44"])
        XCTAssertEqual(Parsers.dscacheutil("name: x\nip_address: 1.2.3.4\nipv6_address: ::1"), ["1.2.3.4"])
        XCTAssertEqual(Parsers.servers("1.1.1.1, 8.8.8.8"), ["1.1.1.1", "8.8.8.8"])
        XCTAssertEqual(Parsers.addresses(Data([192, 168, 220, 2, 116, 228, 111, 118])), ["192.168.220.2", "116.228.111.118"])
        XCTAssertFalse(Parsers.isValidDomain("-f/etc/passwd"))
    }

    func testHealth() {
        let gateway = ["192.168.220.2"]
        XCTAssertEqual(Parsers.evaluate(system: gateway, expected: gateway), .healthy)
        XCTAssertTrue(Parsers.evaluate(system: ["69.171.235.22"], expected: gateway).needsRepair)
        XCTAssertEqual(Parsers.evaluate(system: [], expected: gateway), .systemFailed)
        XCTAssertEqual(Parsers.evaluate(system: ["1.2.3.4"], expected: []), .preferredUnreachable)
        XCTAssertEqual(Parsers.evaluate(system: ["198.18.0.5"], expected: gateway), .proxied)
    }
}
