import XCTest

final class MacPilotTests: XCTestCase {
    private let services = ["Wi-Fi", "USB 10/100/1000 LAN"]

    func testRepairCommands() throws {
        let lines = try DNSCommands.build(.repair, service: "Wi-Fi", servers: ["192.0.2.1"],
                                          knownServices: services).map { $0.joined(separator: " ") }
        let flush = ["/usr/bin/dscacheutil -flushcache", "/usr/bin/killall -HUP mDNSResponder"]
        XCTAssertEqual(lines, ["/usr/sbin/networksetup -setdnsservers Wi-Fi 192.0.2.1"] + flush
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
        XCTAssertEqual(Parsers.addresses(Data([192, 0, 2, 1, 192, 0, 2, 2])), ["192.0.2.1", "192.0.2.2"])
        XCTAssertFalse(Parsers.isValidDomain("-f/etc/passwd"))
    }

    func testHealth() {
        let reference = ["192.0.2.1"]
        XCTAssertEqual(Parsers.evaluate(system: reference, expected: reference), .healthy)
        XCTAssertTrue(Parsers.evaluate(system: ["69.171.235.22"], expected: reference).needsRepair)
        XCTAssertEqual(Parsers.evaluate(system: [], expected: reference), .systemFailed)
        XCTAssertEqual(Parsers.evaluate(system: ["1.2.3.4"], expected: []), .preferredUnreachable)
        XCTAssertEqual(Parsers.evaluate(system: ["198.18.0.5"], expected: reference), .proxied)
    }

    func testHealthWithoutPreferredDNS() {
        XCTAssertEqual(Parsers.evaluate(system: ["1.2.3.4"], expected: ["5.6.7.8"], compare: false), .healthy)
        XCTAssertEqual(Parsers.evaluate(system: [], expected: ["5.6.7.8"], compare: false), .systemFailed)
        XCTAssertEqual(Parsers.evaluate(system: [], expected: [], compare: false), .preferredUnreachable)
    }

    func testServiceDevices() {
        let output = """
        An asterisk (*) denotes that a network service is disabled.
        (1) USB LAN
        (Hardware Port: USB LAN, Device: en7)

        (*) Old
        (Hardware Port: Old, Device: en9)

        (2) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en0)

        (3) Some VPN
        (Hardware Port: com.example.vpn, Device: )
        """
        let result = DNSCommands.serviceDevices(output)
        XCTAssertEqual(result.map(\.name), ["USB LAN", "Wi-Fi"])
        XCTAssertEqual(result.map(\.device), ["en7", "en0"])
    }

    func testIsolationParsing() {
        XCTAssertEqual(Isolation.parse("URL: (null)\nEnabled: No"), .init())
        let ours = Isolation.parse("URL: \(Isolation.pacURL)\nEnabled: Yes")
        XCTAssertTrue(ours.isOurs && ours.enabled)
        XCTAssertFalse(Isolation.parse("URL: http://other/x.pac\nEnabled: Yes").isOurs)
        XCTAssertTrue(Isolation.parse("Enabled: Yes\nServer: 1.2.3.4\nPort: 1\nAuthenticated Proxy Enabled: 0").enabled)
    }

    func testDomainMatching() {
        XCTAssertTrue(LocalProxy.matches("API.github.com", ["github.com"]))
        XCTAssertFalse(LocalProxy.matches("evilgithub.com", ["github.com"]))
        XCTAssertFalse(LocalProxy.pac(domains: ["a\"b"], port: 1).contains("a\"b"))
    }

    func testProxyServesPacAndRejectsOthers() async throws {
        let proxy = LocalProxy()
        try await proxy.start(domains: ["github.com"], port: 17999)
        defer { proxy.stop() }
        let pac = CommandRunner.run(["/usr/bin/curl", "--noproxy", "*", "-s", "http://127.0.0.1:17999/proxy.pac"]).output
        XCTAssertTrue(pac.contains("PROXY 127.0.0.1:17999; DIRECT"))
        let denied = CommandRunner.run(["/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_connect}", "--noproxy", "",
                                        "-x", "http://127.0.0.1:17999", "https://example.com/"]).output
        XCTAssertEqual(denied, "403")
    }

    func testOldSettingsSurviveUpgrade() {
        let old = Data(#"{"service":"USB LAN","preferredDNS":["192.0.2.1"]}"#.utf8)
        let settings = Storage.decodeSettings(old)
        XCTAssertEqual(settings.service, "USB LAN")
        XCTAssertEqual(settings.preferredDNS, ["192.0.2.1"])
        XCTAssertEqual(settings.isolationDomains, LocalProxy.defaultDomains)
    }

    /// 解析失败必须直接报错，不能交给系统改走代理（会连回自己形成循环）。
    func testUnresolvableHostFailsWithoutLooping() async throws {
        let proxy = LocalProxy()
        try await proxy.start(domains: ["nope.invalid"], port: 17996)
        defer { proxy.stop() }
        let code = CommandRunner.run(["/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_connect}", "--noproxy", "",
                                      "-x", "http://127.0.0.1:17996", "https://nope.invalid/"]).output
        XCTAssertEqual(code, "502")
        XCTAssertFalse(LocalProxy.matches("192.0.2.1", ["2.1"]))
        XCTAssertTrue(LocalProxy.pac(domains: ["github.com"], port: 1).contains("test(host)"))
    }
}
