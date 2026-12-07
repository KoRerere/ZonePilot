# ZonePilot

从 macOS 菜单栏选择应用启动时使用的时区。适用于 macOS 13 及以上版本，支持 Apple 芯片和 Intel Mac。

## 快速安装（其他 Mac 直接使用）

仓库已包含编译好的通用版 `ZonePilot.app`（支持 Apple 芯片与 Intel Mac），在终端执行下面一行命令即可下载、安装到「应用程序」并打开：

```bash
git clone https://github.com/KoRerere/ZonePilot.git ~/ZonePilot && cp -R ~/ZonePilot/ZonePilot.app /Applications/ && xattr -dr com.apple.quarantine /Applications/ZonePilot.app && open /Applications/ZonePilot.app
```

如果希望在本地重新编译源码再安装：

```bash
git clone https://github.com/KoRerere/ZonePilot.git ~/ZonePilot && cd ~/ZonePilot && ./build.sh && cp -R ZonePilot.app /Applications/ && open /Applications/ZonePilot.app
```

## 使用方法

1. 打开 `ZonePilot.app` 进入管理面板。左键点击菜单栏里的沙漏和时间可查看当前时区与已启用的应用，右键菜单栏图标可快速打开管理面板、刷新或退出。
2. 弹窗右上角提供**刷新**、**设置**和**退出**快捷按钮。
3. 在左侧「设置时区」中点击「更改时区…」选择共用时区（例如新加坡）。
4. 在「管理应用」中搜索并开启需要使用该时区的应用，点击右上角**「一键重启」**可批量退出并按设定时区重新启动正在运行的已选应用。
5. 开启「ZonePilot 设置」中的**「自动接管已启用应用的启动」**后，从 Dock、Spotlight 或访达打开已启用且支持接管的应用时，ZonePilot 会按设定时区重新启动它。企业微信使用手动启动方式：先正常退出，再到 ZonePilot 菜单栏列表中右键选择「按设定时区打开」。
6. 侧栏中的「ZonePilot 设置」同时控制 ZonePilot 是否随登录出现在菜单栏。

在菜单栏下拉中关闭应用开关后，可在同一次打开期间重新开启；点击刷新或下次打开时，已关闭的应用会从下拉列表隐藏，可在管理面板中重新开启。

## 时区如何生效

ZonePilot 经 macOS 的应用启动服务为新进程传入 `TZ` 环境变量。时区依据该地区的规则自动处理夏令时，Mac 的系统时区和时钟保持原样。有些应用或网站使用自己的账户、服务端或系统时区设置，可在应用内确认显示时间是否采用了所选时区。

## 源码和构建

`Sources` 保存 SwiftUI 和 AppKit 源码。`Resources` 保存应用包配置、登录代理配置和图标资源。安装 Xcode Command Line Tools 后，在项目目录执行 `./build.sh` 可重新生成 `ZonePilot.app`。本地构建使用临时签名。为兼容旧版本，应用继续从 `~/Library/Application Support/Clock Master/settings.json` 读取和保存现有设置。

应用图标使用 [Untitled UI 的 Hourglass Badge](https://www.untitledui.com/resources/logos)。可在 [Untitled UI Logos](https://www.untitledui.com/logos) 查看使用授权。
