# TailscaleNetworkMonitor

<img src="docs/AppIcon.png" width="96" align="right" alt="深墨底色上的银白色网络节点">

在 macOS 菜单栏查看 Tailscale 的活跃设备数量和连接路径。点开图标可以看到每台设备的名称、路径和地址。

<img src="docs/icons.png" width="331" alt="从左到右为空闲、直连、UDP 中继、DERP 中继、直连 3 台、直连 2 台和 DERP 中继 1 台">

从左到右依次为以下状态。

1. **空闲**　三个断开的空心节点。没有活跃连接时仍能打开菜单，查看 Tailscale 是否已断开、需要登录或暂时无法读取。
2. **直连**　两个实心点直接相连。
3. **UDP 中继**　中间的空心节点代表 tailnet 中负责转发的另一台设备，即 Tailscale 的 Peer Relay。
4. **DERP 中继**　云朵代表经由 DERP 服务器转发。
5. 直连 3 台。多于一台时，图标后面写台数。
6. 直连 2 台、DERP 中继 1 台。路径不同时分开计数。

## 设置与实时活动

点菜单栏图标后选「设置…」，或者从访达、启动台或 Spotlight 打开应用。设置中可以看到三种路径各有几台设备。默认开启「无活跃连接时也显示图标」，关掉后有活跃连接时图标会自动回来。

在 [macOS 27.3 及以上版本](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy)上，实时活动可以独立于菜单栏图标显示。监控依据是本机所有活跃的 Tailscale 连接，无法判断你是否正在远程协助。

| 实时活动 | 显示条件 |
| --- | --- |
| 关闭 | 仅使用菜单栏图标 |
| 仅 DERP（默认） | 至少一台设备经 DERP 中继 |
| 任意中继 | 至少一台设备经 UDP 或 DERP 中继 |
| 所有连接 | 至少一台活跃设备 |

- 自动触发前会等条件持续满足至少 5 秒，避开建连时短暂的中继。后台启动前会显示一条不抢焦点的路径提示。手动切换规则立即生效。
- 收起时，绿色两点一线表示直连，蓝色三节点表示 UDP 中继，橙色云朵表示 DERP。不同路径并存时优先显示 DERP，其次是 UDP 中继。
- 单台只显示图形。多台时数字表示图形所代表的路径上有几台设备。例如两台直连、一台 DERP，收起时显示橙色云朵和 1。展开活动可查看全部计数。
- 条件解除时自动结束。手动关闭后，同一轮连接不会反复开启，可在设置中重试。实时活动仅接收三项计数，设备名称和地址只在应用自身的菜单里显示。

## 安装

需要 macOS 14.4 或更高版本、Xcode 命令行工具，以及 Tailscale 的[独立版](https://tailscale.com/download/mac)。

```bash
make install
```

这会编译程序，装到 `/Applications` 并在后台启动。要使用实时活动，请用 macOS 27.3 或更新的 SDK 编译并安装，确保系统能注册 WidgetKit 扩展。旧版 SDK 自动省略扩展，旧版系统仍可使用菜单栏和设置。

`make run` 可试用菜单栏和设置界面。`make test` 检查路径规则、计数、延迟、关闭行为和图形。`make uninstall` 卸载应用。

想在登录时自动启动，到「系统设置 → 通用 → 登录项」里添加它。

## 找不到图标时

在访达或 Spotlight **再次打开 TailscaleNetworkMonitor**，进入设置，检查「无活跃连接时也显示图标」。即使菜单栏图标已隐藏，仍能从这里重新打开它。

- 在「系统设置 → 菜单栏」检查是否允许应用显示。菜单栏空间不足时，macOS 可能把项目收入折叠区。
- 使用 Barbee 时，如果展开后仍找不到，保持监控程序运行，在 Barbee 偏好设置里临时暂停再启用。若布局列表没有更新，可重启 Barbee，再检查「菜单栏布局」中的「显示的项目」。

## 工作方式

- **活跃连接**需要最近 45 秒内向对方发过数据且 WireGuard 会话有效。空闲的 SSH 会话可能还连着，但不计入活跃设备数。
- **刷新速度**由本机事件和定时轮询共同决定。收到会话事件后约 0.2 秒重读状态。会话有效时约每 3 秒轮询，否则约每 15 秒轮询。Tailscale 1.102 之前的版本主要依靠轮询。
- **权限**只涉及本机的 Tailscale LocalAPI，优先使用只读凭证，不向其他设备发送探测流量。

App Store 版 Tailscale 和单独安装的开源 `tailscaled` 使用其他方式提供 LocalAPI，目前不支持。

[main.m](main.m) 读取本机状态并管理菜单栏。[Routes.swift](Routes.swift) 共享路径图形、计数和显示规则。[RouteController.swift](RouteController.swift) 提供设置窗口。[NativeActivity.swift](NativeActivity.swift) 管理活动生命周期，[WidgetKit 扩展](LiveActivity/RouteWidget.swift) 负责显示。项目没有第三方依赖。

## 应用图标

[AppIcon.icon](AppIcon.icon) 保存 [SVG 前景](AppIcon.icon/Assets/01-Route.svg)、背景和 Liquid Glass 材质配置。圆角、光照和各外观由 Apple 工具处理。菜单栏使用 AppKit 单色模板图，按系统深浅自动着色。

[图标工作流](.github/workflows/icons.yml) 在图标源文件或工作流变化时使用 Xcode 编译。更新图标后，下载 `macOS-icons` 构建产物，将其中的 `Resources/Assets.car` 和 `Resources/AppIcon.icns` 一起更新到仓库的 [Resources](Resources/) 目录。前者包含分层图标，后者供旧系统使用。日常 `make install` 直接使用这两份资源，无需完整 Xcode。
