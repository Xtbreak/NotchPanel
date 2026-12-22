# ADR 0001：采用纯原生 Swift + AppKit + SwiftUI 零 WebView 架构

- **状态**：已采纳
- **日期**：2026-12-22

## 背景
现有 Electron 版 TO-DO Panel 常驻 5 个进程，总内存占用约 385 MB（活跃 RSS 约 190 MB）、静置 CPU 1%–6%，且展开与后台录音存在严重状态耦合。检查本机「浮引」后确认其低占用源于纯原生 Swift + AppKit + SwiftUI 单主进程架构，且无需整套网页主壳。

## 决策
- 全应用使用 Swift 6 + AppKit（刘海无焦点面板、暗色毛玻璃弹窗、屏幕几何、`NSTextView`）+ SwiftUI（五大工作台页面与设置页）构建单主进程常驻应用（`LSUIElement = true`）。
- 彻底禁止引入 `WebKit` / `WKWebView`：笔记模块采用原生 `NSTextView` 与轻量块级 Markdown 渲染器实现，避免拉起 `WebKit.WebContent`、`WebKit.GPU`、`WebKit.Networking` 三个 XPC 进程。
- 数据存储直接链接系统自带 `libsqlite3`，凭据直接走 `Security.framework` Keychain，零重型第三方依赖。

## 影响
- 彻底放弃 Windows 兼容与上游 Electron 仓 PR 同步，成为独立 macOS 原生应用。
- 预期包体积从 248 MB 降至 ≤ 25 MB，静置活跃内存压至 ≤ 60 MB，展开面板即刻响应无需重载休眠页面。
