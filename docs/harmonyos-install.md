# HarmonyOS 侧载指南

VelaLink 的 HarmonyOS 开发者预览版适用于 **HarmonyOS 6.1 或更高版本的 ARM64 设备**。GitHub 提供未签名的 `.hap` 文件。真机侧载前，需要配置适用于你自己设备的调试签名。请在你有权调试的设备上操作。 [华为真机调试和测试包安装说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/app-debugging-faq-0005/)

## 1. 下载并校验

1. 打开 [VelaLink Releases](https://github.com/mo-miller-685/VelaLink/releases)，展开对应版本下的 **Assets**，下载名称以 `-HarmonyOS-arm64-unsigned.hap` 结尾的文件和同一版本的 `SHA256SUMS.txt`。
2. 把两个文件放在同一目录。用 PowerShell 进入该目录，运行下面的命令，比对输出的 SHA-256 与校验文件中对应文件名那一行的值。校验的是刚下载的原始 HAP，工具签名后文件的 SHA-256 会改变。

```powershell
Get-ChildItem -File -Filter '*-HarmonyOS-arm64-unsigned.hap' | Get-FileHash -Algorithm SHA256 | Format-List Algorithm,Hash,Path
Get-Content -LiteralPath .\SHA256SUMS.txt
```

## 2. 使用小白调试助手

以下以 Windows 电脑和无线调试为例。小白调试助手是独立项目，按钮名称随工具版本而异。 [小白调试助手项目](https://github.com/likuai2010/auto-installer) · [Kazumi 的 HarmonyOS 安装指南](https://kazumi.app/docs/misc/how-to-install-in-ohos/)

1. 从 [小白调试助手 Releases](https://github.com/likuai2010/auto-installer/releases) 下载 Windows 版本，解压后启动。若该版本提示缺少 Java，按工具说明安装 Java。
2. 将电脑和 HarmonyOS 设备连到同一个可信局域网。在设备的「设置」中搜索「关于本机」，连续点击「软件版本」开启开发者模式。返回「设置」并搜索「开发者选项」，打开「无线调试」，查看当前的 IP 地址和端口。
3. 在工具中打开「连接设备」，输入刚才的 IP 地址和端口。设备弹出调试授权时，确认是自己的电脑再允许。
4. 按工具引导为自己的设备准备调试签名。需要登录华为开发者账号时，在工具打开的华为官方页面上完成授权。若版本支持自定义调试证书，也可以导入自己的证书和配置文件。
5. 在工具里点「选择」，选中下载的 VelaLink `.hap`。确认包名为 `com.velalink.mobile` 并选择对应设备。点击「开始调试」，等签名和安装完成，再从桌面启动 VelaLink。
6. 安装完成后可以关闭「无线调试」。下一次侧载时，重新打开并查看当前地址和端口。

## 3. 使用 DevEco Studio

1. 获取与所下载版本对应的 [GitHub 标签源码](https://github.com/mo-miller-685/VelaLink/tags)，按照 [HarmonyOS 构建说明](../harmony/README.md) 准备本地工程和原生库。
2. 用 DevEco Studio 打开 `harmony/`。在设备的「开发者选项」中启用 USB 调试，用 USB 连接电脑，并在设备上确认调试授权。
3. 在 DevEco Studio 的 **File → Project Structure → Signing Configs** 为当前工程配置自己的调试签名。选择连接的设备，点击 **Run**，由 DevEco Studio 构建、签名并安装。已有本机签好的 HAP 时，也可以运行 `hdc install "你的已签名 HAP 路径"`。 [华为真机调试和测试包安装说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/app-debugging-faq-0005/)

## 安装失败时

| 现象 | 检查项 |
| --- | --- |
| 工具找不到设备 | 确认调试已开启、设备已授权。使用无线调试时，检查两端网络和当前 IP 地址、端口。 |
| 提示签名或调试配置无效 | 检查调试签名的有效期和设备范围，更新配置后重新签名。直接将未签名包交给 `hdc install` 也会失败。 |
| 覆盖安装报签名不一致 | 用上一次安装时的同一套签名。如果需要更换签名，先备份本地配置，再考虑卸载旧版。卸载可能删除本地数据。 |
| 系统版本不满足要求 | 在「关于本机」确认系统为 HarmonyOS 6.1 或以上，再核对所选附件是 ARM64 HAP。 |

提交安装问题时，可以附上系统版本、VelaLink 版本和脱敏后的报错。请移除调试地址、设备标识、账号和证书信息。
