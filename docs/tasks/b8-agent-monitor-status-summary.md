**B8 已完成，指定单测 13/13 全部通过。**

- 实现 `refreshNow()`，立即重扫目录、日志和 Claude statusline 配置。
- 完善 Codex、Claude 五种连接状态及中文提示，支持 Claude 无会话时独立上报额度。
- 支持注入 `claudeSettingsURL`，只读检测限制为 256 KB。
- 完善快照去重，适配 Antigravity 默认关闭。
- 新增 3 项单测，覆盖连接状态、手动刷新及额度过期。

仅修改指定的两个 Swift 文件，均未超过 450 行。未修改 Core、UI，未运行全仓测试或绑定端口的集成测试。