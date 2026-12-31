<p align="center">
  <img src="assets/logo.png" width="128" height="128" alt="ZonePilot Logo" />
</p>

<h1 align="center">ZonePilot</h1>

<p align="center">
  一款轻量的 <strong>macOS 原生独立应用（Swift + SwiftUI）</strong>，支持在不修改系统全局时区的前提下，为任意 macOS 软件单独指定独立时区启动或重启。
</p>

## 主要功能

- **按软件独立设置时区**：通过向目标进程注入 `TZ` 与 `__XPC_TZ` 环境变量，使该应用（及其 WebKit/XPC 子服务）运行在指定 IANA 时区下，不影响系统时间和其他软件。
- **居中毛玻璃悬浮面板（`⌥ + Space`）**：全局快捷键随时呼出/收起，支持全键盘操作（`↑/↓` 选择、`↵` 启动、`⌘↵` 选时区、`⌘⇧P` 置顶、`⌘⇧F` 访达定位、`⌘S` 仅记住时区、`⌘K` 操作菜单、`Esc` 返回/隐藏）。
- **顶部菜单栏常驻**：右上角实时显示目标时区所属国家**国旗 + 当前时间**，点击弹出带 Lucide 矢量图标与滑动高亮动画的控制面板，一键启动置顶/常用软件或通过侧边二级菜单切换全局默认时区。
- **安全重启与校验**：若目标软件正在运行，先弹窗确认后通过 AppleScript 优雅退出（必要时回退 `SIGTERM`），启动后校验新进程环境变量。
- **开机自启动**：支持在顶部菜单栏一键开关开机静默自启。
- **GitHub Releases 自动检查更新**：支持手动检查更新，且每天首次打开电脑/唤醒时静默检查最新版本并提示更新。

## 构建与打包

需要 macOS 14+ 及 Xcode Command Line Tools（Swift 5.9+）：

```bash
chmod +x build_app.sh
./build_app.sh
```

编译完成后会在桌面生成 `ZonePilot.app`，拖入 `/Applications`（应用程序）即可使用。

发新版时可指定版本号重新打包：

```bash
APP_VERSION="1.0.1" GITHUB_REPO="KoRerere/ZonePilot" ./build_app.sh
```

## License

MIT
