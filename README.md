# MacPilot

macOS 菜单栏 DNS 工具：一键修复 DNS，不用再打开终端敲命令。

支持 macOS 13 及以上，Apple 芯片和 Intel 通用。所有功能在本地运行，不收集数据。

## 功能

- **一键修复 DNS**：菜单栏、主窗口或全局快捷键 `⌃⌥⌘D` 触发
- **DNS 管理**：清理缓存、恢复自动获取、切换和编辑 DNS 方案
- **连接隔离**：修复通过透明代理访问 GitHub 时偶发的 `Fastly error: unknown domain`
- **异常检测**：对比系统解析结果与首选 DNS，在网络变化、VPN 断开、唤醒后检查，可提醒或自动修复
- **免密码执行**：通过特权助手完成，首次批准后不再输入密码
- 操作日志、开机启动、深色模式

## 一键修复做了什么

1. 把当前网络服务的 DNS 重设一遍，并刷新缓存
2. 恢复自动获取 DNS，再次刷新缓存

等同于以下命令，其中的网络服务和 DNS 地址会自动识别：

```bash
sudo networksetup -setdnsservers <网络服务> <DNS 地址>
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder
sudo networksetup -setdnsservers <网络服务> empty
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder
```

## 连接隔离

有些网关（例如透明代理）会把多个域名解析到同一个 IP。如果这些域名的证书又互相覆盖，浏览器会复用已有的连接，把 `github.com` 的请求发给只服务 `githubusercontent.com` 的 CDN，于是出现 `Fastly error: unknown domain: github.com`。清理 DNS 缓存解决不了这个问题。

开启后，MacPilot 在 `127.0.0.1:17653` 提供自动代理配置（PAC），让列表中的域名各用独立的隧道：

- 只转发列表内域名的 HTTPS 连接，不解密内容，其他流量不受影响
- 已配置其他代理的网络会被跳过
- MacPilot 退出后浏览器自动改为直连，建议同时打开「登录时自动启动」

## 设置

默认配置可以直接使用，按需调整：

版本号显示在侧边栏底部、菜单栏菜单和「设置 → 关于」。

| 设置 | 默认 | 说明 |
|---|---|---|
| 网络服务 | 自动选择 | 当前正在使用的网络，也可以指定 |
| 首选 DNS | 空 | 留空时使用路由器下发的 DNS；填写后还会对比解析结果，发现不一致时提示异常 |
| 修复完成后 | 恢复自动获取 | 填写首选 DNS 后，可改为固定使用它 |
| 检测域名 | `dns.google` | 用于检测的域名，应选择 IP 固定的域名，否则可能误报 |

## 安装

1. 从 [Releases](../../releases) 下载 `MacPilot.dmg`，把应用拖到「应用程序」。
2. 应用未经苹果公证，首次打开若被拦截，到「系统设置 → 隐私与安全性」点击「仍要打开」。
3. 可选：在「设置 → 免密码执行」安装特权助手，并在系统设置中允许。

特权助手只在使用 Developer ID 证书签名的版本中可用。临时签名的版本每次操作会弹出系统授权窗口，各 Release 的说明中会注明签名方式。

## 开发

需要 Xcode 26 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
./scripts/build.sh           # 测试、构建并打包到 dist/MacPilot.dmg
TEAM_ID=你的TeamID ./scripts/build.sh   # 使用自己的 Developer ID 证书
ADHOC=1 ./scripts/build.sh   # 没有开发者证书时使用
```

| 目录 | 内容 |
|---|---|
| `App/` | SwiftUI 应用 |
| `Helper/` | 以 root 运行的特权助手 |
| `Shared/` | 两者共用的命令生成、参数校验和 XPC 协议 |
| `Tests/` | 单元测试 |

特权助手只接受固定的几种操作（刷新、设置、恢复自动、修复、开关连接隔离），会校验调用方签名和参数，不执行任意命令。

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

Fork 后使用自己的证书，还需在仓库 Variables 中设置 `TEAM_ID`。

## 许可证

[MIT](LICENSE)
