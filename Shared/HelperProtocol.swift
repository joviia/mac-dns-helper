import Foundation

enum HelperInfo {
    static let machService = "com.zhouwei.macpilot.helper"
    static let plistName = "com.zhouwei.macpilot.helper.plist"
    private static let team = "Z89YV44V6R"

    /// 双向校验：助手只接受本应用的连接，应用也只信任自己的助手。
    static let appRequirement = requirement("com.zhouwei.macpilot")
    static let helperRequirement = requirement("com.zhouwei.macpilot.helper")

    private static func requirement(_ identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

@objc protocol HelperProtocol {
    func perform(_ operation: String, service: String, servers: [String],
                 withReply reply: @escaping (Bool, String) -> Void)
}
