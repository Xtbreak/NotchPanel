# NotchPanel 性能基线记录

验收目标：应用包体积 ≤ 25 MB、静置活跃内存（RSS）≤ 60 MB、静置 CPU < 0.5%、展开响应 < 100ms。

| 里程碑节点 | 日期 | Git 提交 | 包体积 | 进程数 | 静置活跃内存 (RSS) | 静置内存 (top MEM / CMPRS) | 静置 CPU | 备注 |
|---|---|---|---:|---:|---:|---:|---:|---|
| 参照：Electron 安装版 | 2026-12-22 | `TO-DO Panel v1.3.0` | 248 MB | 5 | ~190 MB | ~385 MB / ~328 MB | 0.2%–6.6% | 含 Chromium GPU / Renderer / Helper |
| 1. 前端 Mock 完成 | 2026-12-22 | Phase 1 `phase1-frontend-baseline` | 4.3 MB | 1 | 54.5 MB | 19 MB / 0 B | 0.0% | 惰性工作台 + 零 WebView，单进程实测 |
| 2. 后端全模块合入 | 2026-12-22 | B1–B6 `main` | 6.1 MB | 1 | 56.8 MB | 33.3 MB / 11 MB | 0.0%–0.1% | 启用 SQLite WAL + 快捷键 + 剪贴板 + 三源 AI 监控 |
| 3. 全量联调发布版 | 2026-12-22 | Live Release `main` | 6.1 MB | 1 | 56.8 MB | 33.3 MB（峰值 33.6 MB） | 0.0% | 零 WebKit 链接，54/54 单测全过，真实数据实时驱动 |
