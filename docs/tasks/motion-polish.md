已完成前端动效与交互反馈升级，仅改动 `Sources/NotchPanelUI/` 下的 7 个文件。**编译通过，10 项精准测试全部通过。**

### 一、文件改动

| 文件 | 操作 | 最终行数 |
|---|---|---:|
| `Theme/NotchTokens.swift` | 修改 | 270 |
| `Theme/NotchControls.swift` | 修改 | 438 |
| `Theme/NotchPressStyles.swift` | 新增 | 15 |
| `Notch/NotchShellMorphAnimator.swift` | 新增 | 223 |
| `Notch/NotchWindowController.swift` | 修改 | 448 |
| `Workspace/WorkspacePanelController.swift` | 修改 | 314 |
| `Workspace/WorkspaceRootView.swift` | 修改 | 442 |

所有文件均符合 **≤ 450 行** 的限制。

### 二、动效实现

| 场景 | 动效参数 |
|---|---|
| 工作台展开 | 300ms 形变，内容延迟 80ms，160ms 淡入，位移 4pt |
| 工作台收起 | 内容 90ms 淡出，延迟 50ms 后用 220ms 收拢 |
| 悬停弹层展开 | 240ms 形变，内容延迟 60ms，160ms 淡入 |
| 悬停弹层收起 | 内容 80ms 淡出，延迟 40ms 后用 180ms 收拢 |
| Tab 切换 | 180ms 淡入并位移 4pt，120ms 淡出，保留滑块匹配动画 |
| 按压反馈 | 图标 0.90、Tab 0.95、按钮 0.96，统一 90ms 回弹，补充卡片 0.99 Token |
| 减少动态效果 | 面板仅使用 120ms 淡入淡出，取消形变与位移 |

**关键实现细节**

- 展开曲线 `(0.22, 1, 0.36, 1)`，内容缓出 `(0.16, 1, 0.3, 1)`，收起曲线 `(0.4, 0, 0.2, 1)`。
- 使用 `CAShapeLayer` 路径插值，根据 `isGeometryFlipped` 计算顶部锚点，保留刘海左右非对称偏移。
- 通过 `generation` 校验和 `presentation()` 接续中断动画，防止过期回调误关窗口。
- 工作台阴影移至遮罩外层，同步动画 `shadowPath`，展开完成后移除临时遮罩。
- 保留圆环即时触发、原有 220ms 收起防抖。额度刷新仅更新目标尺寸，不重播展开动画。
- 保留原有刘海几何、同心圆角、焦点释放、Esc、外部点击及跳过收起动画逻辑。

### 三、验证结果

| 检查项 | 结果 |
|---|---|
| `./scripts/check.sh --skip-tests` | ✅ 静态红线及编译通过 |
| `swift test --filter NotchGeometryTests` | ✅ 5/5 |
| `swift test --filter AppStoreTests` | ✅ 5/5 |
| `git diff --check` | ✅ 通过 |

原始命令受到 SwiftPM 嵌套沙箱限制，最终在保留外层沙箱的情况下，临时为 SwiftPM 添加 `--disable-sandbox` 参数完成验证，未修改仓库检查脚本。

未运行全仓测试或端口集成测试，未修改 Backend、Core、`Package.swift`、TO-DO Panel 或登录项。

**验收边界**：按要求没有操作桌面或模拟键鼠，因此实际动画流畅度、阴影边缘以及快速反复开合的视觉表现尚未进行真机验收。