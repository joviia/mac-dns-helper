import Foundation
import Security

enum HelperInfo {
    static let machService = "com.zhouwei.macpilot.helper"
    static let plistName = "com.zhouwei.macpilot.helper.plist"
    /// 取自身签名的 Team ID，换证书构建时不用改代码。临时签名没有 Team ID。
    static let team: String? = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// 双向校验：助手只接受本应用的连接，应用也只信任自己的助手。
    static let appRequirement = requirement("com.zhouwei.macpilot")
    static let helperRequirement = requirement("com.zhouwei.macpilot.helper")

    private static func requirement(_ identifier: String) -> String {
        guard let team else { return "never" }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

@objc protocol HelperProtocol {
    func perform(_ operation: String, service: String, servers: [String],
                 withReply reply: @escaping (Bool, String) -> Void)
}
