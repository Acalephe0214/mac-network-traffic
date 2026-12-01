# 网络流量 / Network Traffic

查看这台 Mac 的本机和公网 IP、实时网速，以及累计上传和下载了多少数据。  
A native Mac app for local and public IP addresses, live transfer speeds, and total bytes sent and received.

[下载 macOS 版 / Download for macOS · v1.1.0 (ZIP)](https://github.com/Acalephe0214/mac-network-traffic/releases/download/v1.1.0/NetworkTraffic-1.1.0-macOS.zip) · [English guide](#english-guide)

<img src="docs/preview.png" width="780" alt="网络流量窗口，使用示例数据展示实时网速、累计流量和 IP 地址。Network Traffic dashboard showing synthetic example data.">

## 中文使用说明

适用于 macOS 12 及以上版本，支持 Intel 和 Apple 芯片。解压 ZIP，把「网络流量.app」拖到「应用程序」并双击打开。窗口每秒更新网速，曲线覆盖最近 60 秒。可在窗口顶部切换中文和英文。

发布包采用本地 ad hoc 签名，未经 Apple Developer ID 签署和公证。如果首次打开时 macOS 提示无法验证开发者，可从下方源码构建。确认下载来源可信后，也可依照 Apple 的说明，仅批准这一款应用。[Apple 打开应用指南](https://support.apple.com/zh-cn/102445)

### 流量从什么时候算起？

| 窗口选项 | 起算时间与范围 |
| --- | --- |
| 本次开机 | 显示系统开机时间，累计可读取的实体网卡字节数，包含打开应用前的流量。开机后接入的网卡从自身计数起点算。打开应用前已移除或复位的网卡，较早的流量可能无法还原。 |
| 本次打开 | 从本次打开后第一次成功读取时算起。新识别的网卡先建立基线，再累计可比较的增量。重新打开应用后从零开始。 |

Wi-Fi 和有线网卡上的局域网传输都计入总量，例如把文件复制到 NAS。VPN 流量在底层网卡计一次，本机回环传输排除在外。单位按十进制换算，1 GB = 1,000,000,000 字节，速度单位是字节每秒。

### 公网 IP 与隐私

本机 IPv4、IPv6 和流量统计都在本机读取。默认在启动、网络变化、唤醒及每五分钟通过 HTTPS 向 ipify 查询公网 IP，必要时改用 icanhazip。这些服务看到的是查询请求的出口 IP，可能是 VPN 或代理地址。要改成手动查询，在「网络」菜单中取消勾选「自动查询公网 IP」，需要时按 ⌘R 刷新。

## English guide

Requires macOS 12 or later on Intel or Apple silicon. Unzip the download, drag **网络流量.app** to Applications, and double-click it. Select **English** at the top of the window. Speeds update every second, and the chart shows the last 60 seconds.

The release uses a local ad hoc signature and has no Apple Developer ID signature or notarization. If Gatekeeper cannot verify the developer, you can build from source below. If you trust the download, Apple also documents how to approve this individual app. [Apple’s guide to opening Mac apps](https://support.apple.com/en-us/102445)

### When do totals start?

| Window setting | What it measures |
| --- | --- |
| Since Boot | Shows the system boot time and adds the available hardware-interface counters, including traffic before launch. An adapter attached later starts with its own counter. Earlier traffic may be unavailable if the adapter was reset or removed before launch. |
| This Session | Starts at the first successful reading after launch. Each newly detected interface gets a baseline, and subsequent comparable increases count toward this session. Reopening the app starts a new session. |

LAN transfers over Wi-Fi or Ethernet count, including copies to a NAS. VPN traffic counts once on the underlying network interface. Local loopback traffic is excluded. Units are decimal, so 1 GB = 1,000,000,000 bytes. Rates are in bytes per second.

### Public IP and privacy

Local IPv4 and IPv6 addresses and traffic totals stay on your Mac. By default, the app checks your public IP over HTTPS on launch, after a network change or wake, and every five minutes. It queries ipify and falls back to icanhazip if needed. The service sees the IP used for the request, which may belong to a VPN or proxy. To switch to manual lookups, uncheck **Network → Automatically Refresh Public IP** and press ⌘R when you want to refresh.

## 源码构建与测试 / Build and test

在安装了 Apple Command Line Tools 的 Mac 上，从仓库根目录运行。  
Run from the repository root on a Mac with Apple Command Line Tools installed.

```sh
zsh tools/build.sh
open "build/网络流量.app"
zsh tools/test.sh
```

可选实机测试会和 macOS 的 `netstat` 对照、发送本机回环流量，并实际访问两个公网 IP 查询服务。  
The optional live tests compare counters and rates with macOS `netstat`, exchange loopback traffic, and contact both public IP services.

```sh
zsh tools/test.sh --live
```

在 macOS 26 上，三轮对照的 54 组上传与下载累计值、51 个速率区间均通过验证。  
On macOS 26, all 54 pairs of upload/download totals and all 51 rate intervals matched the independent reference bounds across three runs.
