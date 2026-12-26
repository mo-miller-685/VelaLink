# VelaLink

VelaLink 是面向 HarmonyOS 和 Windows 的网络配置、流量分流和连接诊断客户端。使用你有权访问的设备、网络和配置，可以查看流量经过的路径、实时速率与连接状态。

VelaLink is a network configuration, traffic routing, and connection diagnostics client for HarmonyOS and Windows. Use it with devices, networks, and configurations you are authorized to access.

## 平台与状态

| 平台 | 开发阶段 | 主要功能 |
| --- | --- | --- |
| HarmonyOS 6.1+ ARM64 | 开发者预览 | 原生 ArkUI，手机和平板窗口适配，系统 VPN、配置导入、代理组、连接详情、流量与诊断 |
| Windows x64 | 实验性客户端 | Tauri 桌面界面，系统代理、线路管理和流量统计，TUN 仍需更多验证 |

功能覆盖以具体设备、系统版本和配置为准。VelaLink 提供客户端工具，节点、订阅和网络接入服务由用户自行选择。启用连接前，请确认你的使用方式符合当地法律法规及网络管理规则。

## 下载与安装

HarmonyOS 6.1+ ARM64 用户可前往 [GitHub Releases](https://github.com/mo-miller-685/VelaLink/releases) 下载开发者预览版。发布附件提供未签名的 `.hap` 和 SHA-256 校验文件。请按 [HarmonyOS 侧载指南](docs/harmonyos-install.md) 校验文件，再使用自己的调试签名安装。指南包含小白调试助手和 DevEco Studio 两种方式。

## HarmonyOS 界面预览

以下是 VelaLink 0.25.0 在 HarmonyOS 真机上的首页、外观与语言、关于页。截图已遮盖节点信息及系统状态栏，并加上设备边框。

<p>
  <img src="docs/images/harmonyos-home-device.png" alt="HarmonyOS 真机首页，展示连接状态、速率和分流模式" width="246">
  <img src="docs/images/harmonyos-theme-device.png" alt="HarmonyOS 真机外观与语言页面，展示配色、字体、字号和字重设置" width="246">
  <img src="docs/images/harmonyos-about-device.png" alt="HarmonyOS 真机关于页，展示检查更新、版本和许可入口" width="246">
</p>

## 从源码构建

### HarmonyOS

需要 DevEco Studio、DevEco SDK、能编译 `openharmony/arm64` 的 OpenHarmony Go 工具链，以及对应的原生 SDK。详细步骤见 [HarmonyOS 说明](harmony/README.md)。

```powershell
cd harmony
if (!(Test-Path -LiteralPath build-profile.json5)) {
    Copy-Item -LiteralPath build-profile.json5.example -Destination build-profile.json5
}
.\native\build-core.ps1 -Go 'C:\path\to\openharmony-go\bin\go.exe'
devecocli build
```

HAP 生成在 `harmony/entry/build/default/outputs/default/`。在测试设备上安装时，请在本机 DevEco Studio 配置自己的调试签名。

### Windows

需要 Node.js、pnpm、Rust MSVC 工具链、Visual Studio C++ Build Tools 和 WebView2。桌面运行和打包需要 mihomo 1.19.34。按 [第三方组件记录](THIRD_PARTY.md) 获取并校验 Windows 核心和对应源码包后，放入以下位置。

- `third_party/mihomo/v1.19.34/mihomo-windows-amd64.exe`
- `third_party/mihomo/source-v1.19.34.tar.gz`

```powershell
cd client
pnpm install --frozen-lockfile
pnpm build
pnpm tauri dev
```

## 反馈与贡献

提交问题时请带上平台、系统版本、VelaLink 版本、能够复现问题的步骤和预期结果。配置示例请使用合成数据，截图和日志请先移除订阅 URL、节点地址、凭据及设备标识。

## 第三方组件

mihomo、地理数据及界面素材的来源、版本和许可见 [第三方组件记录](THIRD_PARTY.md) 及相关源码目录。第三方组件保留各自的版权声明和许可证。

## 项目许可

VelaLink 自有源码按 [GPL-3.0-only](LICENSE) 发布，允许符合许可证的商业使用。第三方组件继续适用各自的许可。
