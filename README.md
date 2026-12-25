# MacPilot

macOS 菜单栏 DNS 工具：一键修复 DNS，不用再打开终端敲命令。

支持 macOS 13 及以上，Apple 芯片和 Intel 通用。所有功能在本地运行，不收集数据。

## 功能

- **一键修复 DNS**：菜单栏、主窗口或全局快捷键 `⌃⌥⌘D` 触发
- **DNS 管理**：清理缓存、恢复自动获取、切换和编辑 DNS 方案
- **异常检测**：对比系统解析结果与首选 DNS，在网络变化、VPN 断开、唤醒后检查，可提醒或自动修复
- **免密码执行**：通过特权助手完成，首次批准后不再输入密码
- 操作日志、开机启动、深色模式

默认的一键修复等同于：

```bash
sudo networksetup -setdnsservers Wi-Fi 192.168.220.2
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder
sudo networksetup -setdnsservers Wi-Fi empty
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder
```

网络服务、首选 DNS 和检测域名都可以在设置中修改。`192.168.220.2` 是作者家里的 DNS 服务器，其他人使用时请先改掉。

## 安装

1. 从 [Releases](../../releases) 下载 `MacPilot.dmg`，把应用拖到「应用程序」。
2. 应用未经苹果公证，首次打开若被拦截，到「系统设置 → 隐私与安全性」点击「仍要打开」。
3. 可选：在「设置 → 特权助手」点击安装，并在系统设置中允许。

特权助手只在使用 Developer ID 证书签名的版本中可用。临时签名的版本每次操作会弹出系统授权窗口，各 Release 的说明中会注明签名方式。

## 开发

需要 Xcode 26 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
./scripts/build.sh           # 测试、构建并打包到 dist/MacPilot.dmg
ADHOC=1 ./scripts/build.sh   # 没有开发者证书时使用
```

用自己的证书签名时，需同时修改 `project.yml` 和 `Shared/HelperProtocol.swift` 中的 Team ID。

| 目录 | 内容 |
|---|---|
| `App/` | SwiftUI 应用 |
| `Helper/` | 以 root 运行的特权助手 |
| `Shared/` | 两者共用的命令生成、参数校验和 XPC 协议 |
| `Tests/` | 单元测试 |

特权助手只接受四种固定操作（刷新、设置、恢复自动、修复），会校验调用方签名和参数，不执行任意命令。

## 发布

推送到 `main` 或提交 PR 会运行测试并构建。推送 `v` 开头的标签会额外发布到 Releases，版本号取自标签：

```bash
git tag v1.0.1
git push origin v1.0.1
```

要让流水线产出 Developer ID 签名的版本，在仓库 Secrets 中配置：

| Secret | 内容 |
|---|---|
| `MACOS_CERT_P12` | Developer ID Application 证书（含私钥）导出为 .p12 后的 Base64 |
| `MACOS_CERT_PASSWORD` | 导出 .p12 时设置的密码 |
