# iPad 真机测试包与 Windows 自签（2026-12-03）

用户要求：生成可用于真机测试的安装包，并在 Windows 准备自签安装环境。
状态：真机 IPA 已生成并下载，runner 与本地包结构/哈希验证通过；Sideloadly 已安装，Apple 组件安装等待 Windows 管理员确认；尚未进行 iPad 签名安装和硬件验收。
本轮边界：允许真机 IPA 打包、分支推送、runner、下载安装工具；无 Apple 账号上传，无 TestFlight、App Store 或公开 Release。

## 构建与身份

基于已通过 77 项 Swift、16 项 UI 与 ci-gate 的功能源码 `1b91efd4`；后续仅补录文档和增加打包流水线。新工作流 `ipados-device.yml` 在打包脚本变更推送时运行，也保留手动入口。使用 Intel macOS 15 / Xcode 26.0.1 / JDK 21，正式 KMP ARM64 框架和应用在同一源码提交构建。

测试包使用已有 Debug 配置，强制 `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG`，不包含 `XNOTES_UI_TESTING` 的回放/夹具按钮。设备架构 arm64，最低 iPadOS 15.6，仅 iPad；显示名称 XNotes Preview，基础应用标识 `com.xnotes.ipados.probe`。构建号采用工作流 run number，源码 SHA 同时写入 Info.plist 与 build-info.json。

产物为未签名 `.ipa`、SHA256SUMS.txt、build-info.json 和安装说明。打包前校验 Mach-O 的 IOS 平台及 arm64，打包后检查 ZIP CRC、Payload 路径、身份、版本、部署目标、设备类型、原生执行文件及本地网络权限说明。不包含账户、私钥、描述文件或 UI 测试 bundle。此产物需在本机签名后安装，不能通过 iPad 点击文件直接安装。

## Windows 准备

安装器按用户目录约定保存到 `D:\Soft`，自签工具优先安装到 `D:\App\Sideloadly`。初次盘点已安装 Microsoft Store Apple Devices，未发现 Sideloadly、桌面版 iTunes/iCloud 或已连接的 iPad；保留现有 Apple Devices。

官方来源：[Sideloadly](https://sideloadly.io/)、其页面提供的 Apple 官方桌面版 iTunes / iCloud 链接。下载后记录哈希和 Authenticode 状态，再执行安装；不把来源核验冒充软件签名有效。

Windows 实际准备结果：Sideloadly NSIS 安装器退出码 0，程序已位于 `D:\App\Sideloadly`；未启动账户登录。安装器无 Authenticode 签名，来源为官方域名，SHA-256 为 `1CCE6847671DCDC625E3DB17CF57BA0AE9A3788597750B6A7D74E08572ACFEB1`。iTunes 12.13.12.3 与官方链接提供的 iCloud 7.21.0.23 均下载完成，Apple Inc. 签名有效；详细哈希保存到交付目录的 `windows-installers.json`。

Apple MSI 组件已解包并按哈希固定，安装脚本把 iTunes/iCloud 主程序指向 D 盘，设备驱动及共享运行库沿用系统路径，不运行账户登录、不自动重启、不卸载已有 Apple Devices。首次管理员启动被 Windows 返回“操作已被用户取消”，因此组件尚未安装，不记为成功。交付目录的 `Install-Apple-Components.cmd` 可由用户手动启动并确认 UAC；结果写到 `D:\Soft\XNotes-Apple-Components-20261203\installation-result.json`，各 MSI 日志同目录保留。

## 首次安装步骤

1. 用数据线连接 iPad，解锁并点击「信任此电脑」。
2. 打开 Windows 的 Sideloadly，确认设备下拉列表为自己的 iPad，拖入本轮 IPA。
3. 在本机输入自己的 Apple 账号，点击 Start，按提示完成密码及双重认证。不要将账号密码或验证码写入 GitHub Secrets、仓库或反馈日志。
4. 按提示开启 iPad「设置 → 隐私与安全 → 开发者模式」，重启并确认；如提示不受信任的开发者，在「设置 → 通用 → VPN 与设备管理」信任自己的签名账号。
5. 首次开启 XNotes Preview 后创建临时测试笔记，验证书写、保存重开、PDF 导入及 Wi-Fi 接收。真实数据先做 `.xnotebook` 整库备份。

免费签名一般有效 7 天、最多 3 个侧载应用。续签和更新保持相同 Apple 账号及最终应用标识，覆盖安装，不通过卸载刷新签名；工具自动刷新依赖电脑运行且能连接设备。见 [Sideloadly FAQ](https://sideloadly.io/faq)。

验收设备：iPad Pro 2018 / iPadOS 26 / Apple Pencil 二代。包结构校验与 runner 测试不等于该设备已安装或硬件性能已通过。

## 首轮打包验证

`df67cef4` 的 [47130250248](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47130250248)通过 Swift 单测、共享模型测试、ARM64 框架和真机应用编译；Mach-O 平台为 IOS。IPA 身份校验因缺失自定义 `XNotesSourceRevision` 字段失败：Xcode 自动 Info.plist 未将任意自定义 INFOPLIST_KEY 写入。改为在未签名暂存副本中明确写入该字段，保持严格身份校验，后续重建验证。失败包未作为可用产物上传。

## 已交付测试包

- 构建源码：`9449b4df0806aeb183e2409fd47f2f392a815ab9`；与通过普通回归的 `1b91efd4` 相比，`ios/` 和 `shared/` 功能源码无变化。
- [打包运行 47132730364](https://github.com/CBBoos0422/xnote-ipados/actions/runs/47132730364)成功：77 项 Swift 测试零失败，共享模型 JVM 测试及 ARM64 框架编译通过，真机应用编译与 IPA 校验通过。
- 版本：`0.1.0 (2)`；应用显示名 `XNotes Preview`；基础应用标识 `com.xnotes.ipados.probe`；Debug / arm64 / 最低 iPadOS 15.6。
- 本地 IPA：`D:\Soft\XNotes-iPad-Test-20261203\XNotes-iPad-9449b4df-unsigned.ipa`，2,857,038 字节。
- IPA SHA-256：`e02a365f67f4d0a0413f20d821ce26f856d6e074e3972915d98c87dcc69a0555`。
- 原始 GitHub artifact SHA-256：`dee1e8408e7d770efe42700da664a96dca9c3ee448bddd8bc3496debb0022734`。下载后校验该哈希、ZIP CRC、文件名清单、IPA 自身哈希及包结构，全部通过。
- 同目录保留 build-info.json、SHA256SUMS.txt、原始项目 LICENSE、安装说明、官方 Windows 安装器核验清单，以及 Sideloadly 和管理员组件安装的启动入口。

当前唯一安装前阻塞是 Windows 管理员确认尚未完成；之后仍需用户本机 Apple 登录/双重认证、iPad 信任及开发者模式。未把未签名包、Windows 文件准备或 runner 成功描述为 iPad 已安装成功。验收结果补录为本地文档提交，远端功能/打包源码保持上述已验证提交。
