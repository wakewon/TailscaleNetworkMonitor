# TailscaleNetworkMonitor

在 macOS 菜单栏显示当前的 Tailscale 连接走哪种路径，以及连着几台设备。没有连接时不显示图标。

<img src="docs/icons.png" width="318" alt="五个示例图标：两点一线；三个相连的节点；云；两点一线加数字 3；两点一线加数字 2 和云加数字 1">

从左到右：

1. **直连**
2. **UDP 中继**，即 Tailscale 的 Peer Relay，经由 tailnet 里的另一台设备转发
3. **DERP 中继**
4. 直连 3 台。多于一台时，图标后面写台数
5. 直连 2 台、DERP 中继 1 台。路径不同时分开计数

点开图标可以看到每台设备的名称、路径和地址。

## 安装

需要 macOS 14.4 或更高版本、Xcode 命令行工具，以及 Tailscale 的[独立版](https://tailscale.com/download/mac)。

```bash
make install
```

这会编译程序，装到 `/Applications` 并启动。只想试用可以用 `make run`，卸载用 `make uninstall`。

想在登录时自动启动，到「系统设置 → 通用 → 登录项」里添加它。

## 说明

- **什么算连接**：最近 45 秒内向对方发过数据，而且 WireGuard 会话有效。前一条就是 `tailscale status` 里的 active。所以一条空闲的 SSH 会话会让图标消失，有数据时再出现。
- **刷新速度**：新建立的连接不到 1 秒就会显示（Tailscale 1.102 之前的版本没有对应的通知，最多等 18 秒）。路径切换最多等 4 秒。
- **权限**：只读取本机的 Tailscale LocalAPI，优先使用 Tailscale 提供的只读凭证，不访问网络。
- **占用**：在 Apple M4、macOS 27.3 上实测，没有连接时内存 7.5 MB、CPU 0.005%；有连接时 11.4 MB、CPU 0.05%。打开过菜单后内存约 20 MB。
- **看不到图标**：如果用了 Bartender、Ice、Barbee 这类菜单栏管理工具，新图标可能被收进折叠区，展开后按住 ⌘ 拖出来即可。
- **没有图标时退出**：`killall TailscaleNetworkMonitor`。

App Store 版 Tailscale 和单独安装的开源 `tailscaled` 用另外的方式提供 LocalAPI，目前不支持。

程序只有一个 Objective-C 文件 [main.m](main.m)，没有第三方依赖。
