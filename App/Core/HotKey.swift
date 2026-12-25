import Carbon
import Foundation

/// 全局快捷键 ⌃⌥⌘D，使用 Carbon 注册，不需要辅助功能权限。
final class HotKey {
    static let shared = HotKey()
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// 返回 false 表示注册失败（通常是被其他应用占用）。
    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            if let ref { UnregisterEventHotKey(ref) }
            ref = nil
            return true
        }
        if ref != nil { return true }
        if !handlerInstalled {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.shared.action?() }
                return noErr
            }, 1, &type, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x4D50_4C54), id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(cmdKey | optionKey | controlKey), id,
                                   GetApplicationEventTarget(), 0, &ref) == noErr
    }
}
