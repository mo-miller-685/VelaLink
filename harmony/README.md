# VelaLink HarmonyOS

HarmonyOS 6.1.0（API 23）及以上的 ARM64 客户端，安装包面向手机、平板和 PC／2-in-1。界面使用原生 ArkUI：

- `HdsNavigation` + `HdsNavDestination` 负责所有页面跳转、标题栏和返回行为。
- 窄窗口使用 `HdsTabs` 底部浮动页签，窗口宽度达到 600vp 时在左侧显示纵向导航并直接切换页签。扣除侧栏后，内容区达到 620vp 时，首页、线路和连接使用双栏。宽屏首页的左栏保留直板的连接控制和速率，右栏显示当前配置和流量图。
- 宽屏设置在左栏保留完整列表，主题等一级设置在旁边居中显示。宽度充足时，更深一级在更右侧打开。父页同时可见时隐藏返回箭头。可拖动分割线，或聚焦后按方向键调整宽度，列表最窄可缩回初始宽度。
- 宽屏线路与连接保留左栏入口，在右栏打开配置、用量和活动连接等子页。子页内容按面板可用宽度排布，宽窗下主要内容区上限为 840vp。管理配置沿用线路卡面，空间足够时可并排查看多张卡片。
- 宽屏线路的扫码、导入和管理按钮位于左栏标题栏。配置详情和代理组页的搜索与分类会一起吸顶。宽窗口和 2 合 1 的分类溢出时可以用左右按钮翻看，节点、连接和运行规则的搜索使用 ArkUI `Search`。
- 原生界面的主要导航、页面标题、操作和说明提供简体中文和英文资源，根据应用或系统语言加载。订阅名称、节点名称及内核原始诊断保留其来源文本。
- 横屏等高度小于 480vp 的窗口会缩小首页流体区域。宽窗口的活动连接列表支持并排查看详情，配置原文和运行日志提供更宽的阅读区域。
- 代理模式、网络模式、节点预览、重命名、移除、终止连接和错误提示使用系统 `bindSheet`。窗口至少为 600 × 480vp 时使用居中面板。首页节点选择使用独立的 `HdsNavDestination`。
- 扫码、本地文件选择、系统分享使用系统能力；HDS Symbol 用于图标。
- VPN 数据与动作仍由 `VpnClient` 提供，原生页面通过 `VpnRuntime` 直接调用，不再经过 ArkWeb JS 桥。

首页流体动画由 `FluidCanvas.ets` 使用 ArkUI Canvas 绘制。切换 Tab、离开首页或切到后台时停止帧回调并移除画布。断开后静止，开启系统减少动效时只绘制静态状态。页面按需消费 `vpnStatus`、`vpnProfiles`、`vpnSettings`、`vpnDelays` 等状态。

`entry/src/main/resources/rawfile/mobile/index.html`、`mobile.js`、`design.css`、`artwork.js` 保留为迁移前的视觉/行为参考，主流程不再加载。

## 构建

从 `harmony` 目录运行以下命令。OpenHarmony Go 需要支持 `openharmony/arm64` 和 cgo。本次使用了 `go1.26.7.ohosv1r1` 与 DevEco NDK。

```powershell
if (!(Test-Path -LiteralPath build-profile.json5)) {
    Copy-Item -LiteralPath build-profile.json5.example -Destination build-profile.json5
}
.\native\build-core.ps1 -Go 'C:\path\to\openharmony-go\bin\go.exe'
devecocli build
```

构建脚本从仓库内的 mihomo 1.19.34 源码编译 `libvelacore.so`。修改 `native/core.go` 或 mihomo 源码后，先重跑 `build-core.ps1`。`devecocli build` 会构建 `libvpnbridge.so`，并将现有的 `libvelacore.so` 一起打包。HAP 位于 `entry/build/default/outputs/default/`。Git 使用无签名的通用配置，安装到手机时使用自己的 DevEco 调试签名。


## 代码结构

- `entry/src/main/ets/pages/Index.ets`：HDS 导航壳、全局状态、全局 `bindSheet`。
- `entry/src/main/ets/pages/*.ets`：四个 Tab 与全部二级页面。
- `entry/src/main/ets/components/`：流体装饰层、线路卡片、流量面板、设置行、节点行。
- `entry/src/main/ets/model/`：`VpnRuntime`、路由参数、Sheet 控制器与数据模型。
- `entry/src/main/ets/ui/`：主题、格式化、HDS 标题栏、共享 Scroller。
- `entry/src/main/ets/services/PlatformServices.ets`：扫码、文件选择、系统分享。

## VPN

「代理」和「IPv6 分流」分别保存配置、选中节点、应用规则、MTU 和测速偏好。代理模式通过系统 VPN 接入 IPv4 和 IPv6，支持规则、全局和直连。IPv6 分流只接管 IPv4，使用具有 IPv6 入口的节点中转并保留系统 IPv6 路径。切换网络模式会停止当前隧道。

导入支持 HTTP / HTTPS 订阅、Clash YAML、JSON、`vela://`、base64 配置，以及 `vmess://` / `vless://` / `trojan://` / `ss://` / `hysteria2://` / `tuic://` 分享链接。导入前在本机校验并预览节点。线路页支持当前配置和备用配置、搜索、排序、重命名、移除、订阅手动/自动刷新、在线切换节点，以及手动和前台定期测速。带 `proxy-groups` 的配置会保留组并支持组内切换；`proxy-providers` 与 `rule-providers` 会被加载。连接页支持按目标搜索、检查路径、单条或全部终止连接，并按模式保留最近 31 天的核心流量统计。设置页提供 DNS 模式（redir-host/fake-ip）、自定义 DNS、域名嗅探、TUN 协议栈和运行日志。

### 规则、集合与内核工具

- 配置详情 → 右上角菜单 → 规则覆写可添加常用域名、IP、端口、网络和规则集合匹配。出站可选系统策略、节点或代理组。mihomo 校验语法及配置引用。规则在下次规则模式连接时生效，优先于订阅规则。若订阅更新删除了覆写所用的出站，更新会提示问题并保留之前的配置。
- 配置原文 → 代理组可新建或编辑 YAML 的手动、测速、故障转移和负载均衡组。结构化编辑会保存一份本地配置副本。配置详情的节点区支持按代理组和测速结果分类。连接时可刷新实际成员并查看当前出站。
- 设置 → 内核工具支持搜索和分页查看当前规则及命中数。集合页支持更新 HTTP 代理集合和规则集合，代理集合可运行 mihomo 健康检查。在线更新直接修改运行内核使用的集合。DNS 页支持按记录类型查询并清除解析缓存。
- 设置 → 高级网络设置 → DNS → 使用配置内的网络设置可启用当前 YAML 的 DNS、Hosts、NTP、嗅探及部分连接参数。未指定的项目使用应用设置，系统 VPN 负责地址族和流量接入。该开关随代理模式保存，重连生效。

规则模式用应用包名控制系统 VPN 的接入范围。输入包名后保存，重新连接时应用名单。第三方普通应用的全量枚举受系统权限约束，因此应用分流保留手动配置入口。配置、认证字段和连接用量保存在应用私有目录，系统分享只发送诊断摘要。 [HarmonyOS VPN Extension 文档](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-net-vpnextension/) · [应用查询权限说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-bundle/)

在「配置详情 → 右上角菜单 → 配置原文」可分页读取已保存的内容。点「导出文件」可通过系统文件选择器另存同一份原文。

分享配置时选择「二维码」会优先编码订阅链接，本地配置可编码原文。UTF-8 内容不超过 2,048 字节时显示一张二维码，超过此容量时打开系统分享面板发送原始配置文件。也可直接分享订阅链接或配置文件。

### 和 Windows 的接入区别

Windows 客户端可以使用系统代理，也可以由 mihomo 建立 TUN 并接管路由。HarmonyOS 使用 VPN Extension 申请授权，由系统建立虚拟网卡并应用路由及包名名单。核心只读取和写入系统交付的 IP 数据包，代理出站通过 `protectProcessNet()` 和 `OH_NetConn_BindSocket` 留在物理网络。Mate 70 上系统会拒绝 Linux gVisor 接口对 VPN 描述符执行 `Fstat`，所以 OpenHarmony 构建使用单独的包收发适配器。

节点测速可在启动 VPN 前运行。首页的连接验证在隧道启动后使用当前会话的出站发起 HTTPS 请求，任一目标有可用响应即可通过验证。两种工作模式各自使用已选线路和地址族策略，通用验证入口没有指定 IPv4 或 IPv6。网络诊断另有应用转发和地址族检测，这些结果不会改变连接状态。出站验证失败时，可以重新验证或断开。启动失败时界面显示出错阶段，系统确认停止后回到未连接状态。

Mate 70（API 26）真机验证了规则模式下应用 HTTPS 请求通过隧道，成功请求期间核心从检测目标接收 5,083 字节。独立验证 IPv6、应用名单命中、网络切换及其他线路仍需分别测试。分发前须核对 [mihomo 的 GPL-3.0 分发要求](../THIRD_PARTY.md)。
