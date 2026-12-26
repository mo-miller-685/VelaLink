# 第三方组件记录

## mihomo

- 来源：[MetaCubeX/mihomo Releases](https://github.com/MetaCubeX/mihomo/releases)
- 版本：`v1.19.34`
- 目标：Windows amd64
- 文件：[mihomo-windows-amd64-v1.19.34.zip](https://github.com/MetaCubeX/mihomo/releases/download/v1.19.34/mihomo-windows-amd64-v1.19.34.zip)
- SHA-256：`f6b855de8722781caea62686f0301f89625fc558d48c1103ffdd98dad7f7f488`
- 本地二进制：`third_party/mihomo/v1.19.34/mihomo-windows-amd64.exe`
- 本地校验：已用 `mihomo-windows-amd64.exe -v` 验证，输出版本为 `Mihomo Meta v1.19.34 windows amd64 with go1.26.11`。
- 源码 tag：`v1.19.34`，对应 commit `0455d0d28c4526937380505153e65a843d8612e8`。
- 本地源码包：`third_party/mihomo/source-v1.19.34.tar.gz`，SHA-256 `a6a5542bbd4e53d3ded82cf21f8dd31185cb3c2da1dbb223f07c05b97a1bf905`。
- 解压目录：`third_party/mihomo/source-v1.19.34/MetaCubeX-mihomo-0455d0d/`。
- 源码许可证：GPL-3.0，分发内核时需要随包提供许可证和对应源码获取方式，并在确定 UI/核心打包方式后完成许可证义务审查。

公开源码包含构建所用的 mihomo 源码和许可证。Windows 的上游发布二进制和源码归档由构建者独立获取。部分包含示例密钥或密码的上游说明、测试与测试资源未纳入公开快照。需要这些示例或完整上游测试时，请使用上述提交的完整上游源码。

本仓库对 mihomo 的下游修改涉及配置解析（`config/config.go`）、平台接入分支（`listener/sing_tun/server_notwindows.go`）和 HarmonyOS TUN 适配（`listener/sing_tun/server_openharmony.go`）。上游对应提交见上文。

## HarmonyOS GeoIP 数据

项目附带 [上游 GPLv3 许可证](licenses/meta-rules-dat-LICENSE.txt)。

- 来源：[MetaCubeX/meta-rules-dat 发布记录](https://github.com/MetaCubeX/meta-rules-dat/releases)，2026-12-14 发布的 `geoip.metadb`。 [生成流程](https://github.com/MetaCubeX/meta-rules-dat/blob/master/.github/workflows/run.yml) · [仓库许可证](https://github.com/MetaCubeX/meta-rules-dat/blob/master/LICENSE)
- SHA-256 为 `49d76c5fbc83414d5858c7565440e3d3848780043a10c99d69bb921b773e66d7`，与上游发行元数据一致。
- 文件随 HAP 打包于 `harmony/entry/src/main/resources/rawfile/mihomo/geoip.metadb`，用于首次连接时离线加载订阅的 `GEOIP` 规则。

## 界面素材

- Windows 客户端使用 [Phosphor Icons](https://github.com/phosphor-icons/core) 的符号，遵循 [MIT 许可证](design/symbols/phosphor/LICENSE)。
- HarmonyOS 的空状态插图源自 SAP UI5 Web Components，来源与 [Apache 2.0 许可证](harmony/entry/src/main/resources/rawfile/licenses/SAP-UI5-LICENSE.txt) 随包保存。
