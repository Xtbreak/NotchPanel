# NotchPanel 实时 Markdown 编辑器工程审计报告

**审计结论：两个线上 Bug 的共同根因已经定位，并在本机 TextKit 1 排版实验中复现。**

当前编辑器最大的架构问题，是把 Markdown 语法的**视觉隐藏、字形排版、光标定位、鼠标命中**交给了同一套 `.null` 字形折叠机制，却没有建立对应的字符位置映射规则。

这会导致原始 Markdown 完全正确，但界面上的圆点、光标、换行和实际编辑位置互相不一致。

另外，本次审计还发现了一个比视觉错位更严重的问题：**AI 智能命名返回时，可能覆盖用户在等待期间新输入的笔记正文，甚至重新插入已经删除的笔记。**

---

## 一、审计范围与验证结果

### 1.1 文件覆盖

已完整通读指定的 7 个文件，共 **2,080 行**。

| 文件 | 行数 | 主要职责 | 风险 |
|---|---:|---|---|
| [LiveMarkdownParser.swift](Sources/NotchPanelCore/Markdown/LiveMarkdownParser.swift) | 394 | Markdown 词法解析、范围计算 | 高 |
| [LiveMarkdownEditorOps.swift](Sources/NotchPanelCore/Markdown/LiveMarkdownEditorOps.swift) | 202 | 回车、删除、缩进、格式化 | 高 |
| [LiveMarkdownLayout.swift](Sources/NotchPanelUI/Workspace/LiveMarkdownLayout.swift) | 355 | 字形折叠、装饰绘制、命中检测 | 极高 |
| [LiveMarkdownStyler.swift](Sources/NotchPanelUI/Workspace/LiveMarkdownStyler.swift) | 322 | 字体、段落、语法隐藏 | 高 |
| [NativeMarkdownEditor.swift](Sources/NotchPanelUI/Workspace/NativeMarkdownEditor.swift) | 434 | NSTextView、事件、SwiftUI 同步 | 极高 |
| [NotesWorkspaceView.swift](Sources/NotchPanelUI/Workspace/NotesWorkspaceView.swift) | 260 | 笔记绑定、切换、删除 | 高 |
| [LiveMarkdownParserTests.swift](Tests/NotchPanelCoreTests/LiveMarkdownParserTests.swift) | 113 | 解析与编辑逻辑单测 | 覆盖不足 |

为核实笔记同步与数据安全，额外只读检查了 `AppStore+Workspace.swift`、`AppStore.swift` 和 `SQLiteRepositories.swift` 的相关调用链。

### 1.2 实际验证情况

| 检测项目 | 结果 |
|---|---|
| 7 个指定文件完整审阅 | 已完成 |
| 现场真实 Markdown 行范围计算 | 已验证 |
| Foundation `.byLines` 真实枚举行为 | 已验证 |
| TextKit 1 `.null` 字形布局 | 已复现两个 Bug 的排版机制 |
| 160 / 320 / 560 pt 宽度对照 | 已验证 |
| `lineRange` / `fullLineRange` 对照 | 已验证 |
| `.controlCharacter + .zeroAdvancement` 替代实验 | 已验证关键布局改善 |
| NSTextView 真实鼠标事件与键盘导航 | 尚未完成端到端验证 |
| 微信输入法真实候选与组合输入 | 未实测 |
| 全仓测试 | 未运行 |
| 文件修改 | 无 |

实验使用本机 macOS 27.3 的原生 AppKit，在内存中构造 `NSTextStorage → NSLayoutManager → NSTextContainer`，复刻项目的字形隐藏逻辑。独立创建完整 `NSTextView` 的无窗口实验未成功，因此下文会明确区分真实排版结果和仍需应用内验证的交互行为。

审计基于当前工作区，Git HEAD 为 `649d1ff`。审计前后工作区状态一致，原有未跟踪文件未改动。

---

# 二、Bug 1 与 Bug 2 根因确认

## 2.1 先还原真实 Markdown

以你提供的第 8 行为相对 UTF-16 索引 `0`，Foundation 实际枚举结果如下。

| 原始行 | 内容 | `lineRange` | `fullLineRange` | `contentStart` | 类型 |
|---|---|---|---|---:|---|
| 8 | `- **产品迭代**：根据用户反馈……` | `{0,32}` | `{0,33}` | 2 | 无序列表 |
| 9 | `- ` | `{33,2}` | `{33,3}` | 35 | 空无序列表 |
| 10 | `**2. 产品专员（产品评测与测试）**` | `{36,20}` | `{36,21}` | 36 | 普通段落＋粗体 |
| 11 | 空行 | `{57,0}` | `{57,1}` | 57 | 普通空段落 |
| 12 | `- ` | `{58,2}` | `{58,3}` | 60 | 空无序列表 |
| 13 | `主要协助项目负责人开展产品验证……` | `{61,33}` | `{61,34}` | 61 | 普通段落 |

这里有三个关键事实。

1. 第 9 行和第 12 行都是合法的空列表项。
2. 第 11 行是真实存在的普通空行。
3. 第 10 行没有使用 `#` 或 `##`，在当前解析器里属于加粗的普通段落，因此此次错位和标题额外段前间距无关。

按照原始 Markdown，正确显示应该是：

```text
• 产品迭代：根据用户反馈与数据分析，持续优化产品功能。
• |
2. 产品专员（产品评测与测试）

• |
主要协助项目负责人开展产品验证、评测及 Demo 演示工作，包括：
```

其中两处 `|` 表示分别点击对应空列表时的预期光标位置。

---

## 2.2 根因一：空列表的所有可见字符都被折叠

**位置**

- `LiveMarkdownParser.swift:204–227`
- `LiveMarkdownStyler.swift:145–157、285–291`
- `LiveMarkdownLayout.swift:30–75`

以第 12 行 `- \n` 为例。

解析器产生的结果正确：

```swift
markerRange = NSRange(location: 58, length: 2)
contentStart = 60
```

样式层执行：

```swift
storage.addAttribute(.paragraphStyle, value: p, range: range)
hideRange(markerRange, in: storage)
```

`hideRange` 添加隐藏属性和透明颜色。

随后布局层执行：

```swift
mutableGlyphs[i] = 0
mutableProps[i] = .null
```

结果为：

| 字符 | 索引 | Glyph 属性 |
|---|---:|---|
| `-` | 58 | `.null` |
| 空格 | 59 | `.null` |
| `\n` | 60 | 正常换行控制字形 |

Apple 对 [GlyphProperty.null](https://developer.apple.com/documentation/appkit/nslayoutmanager/glyphproperty/null) 的定义明确指出，布局管理器会忽略该字形。

**问题在于，这两个隐藏字形仍然有字符索引和字形索引，但它们对应的排版行可能已经发生变化。**

这正是后续所有错位的基础。

---

## 2.3 根因二：`firstNonHiddenLocation` 回退到了隐藏字符

**位置：`LiveMarkdownLayout.swift:304–324`**

这是当前代码里最直接的错误。

```swift
private func firstNonHiddenLocation(
    in line: MarkdownLineInfo,
    storage: NSTextStorage
) -> Int {
    let limit = min(NSMaxRange(line.lineRange), storage.length)
    var loc = min(line.contentStart, limit)

    while loc < limit {
        if (storage.attribute(
            .liveMarkdownHidden,
            at: loc,
            effectiveRange: nil
        ) as? Bool) != true {
            return loc
        }
        loc += 1
    }

    return min(
        line.lineRange.location,
        max(0, storage.length - 1)
    )
}
```

代入第 12 行：

```text
lineRange.location = 58
lineRange.length   = 2
contentStart       = 60
limit              = 60
loc                = 60
```

因此：

```swift
while 60 < 60
```

循环一次都不会执行。

函数最终返回：

```swift
58
```

也就是已经被设为 `.null` 的 `-`。

接下来：

```swift
let glyphIdx = glyphIndexForCharacter(at: safeLoc)

return lineFragmentRect(
    forGlyphAt: glyphIdx,
    effectiveRange: nil
)
```

布局管理器根据隐藏的 `-` 查询装饰位置。

**这个函数名叫 `firstNonHiddenLocation`，但在最需要它的空列表场景下，恰好返回了隐藏字符。**

空任务、空引用也会进入相同的失败路径。

---

## 2.4 TextKit 1 真实排版实验

我使用你给出的原始文本，在 560 pt 宽度下复刻当前 `.null` 方案，得到以下结果。

坐标均为文本容器内部坐标，单位为 pt。

| 原始行 | 检查对象 | 字符索引 | 所属排版行 Y | 正确排版行 Y |
|---|---|---:|---:|---:|
| 8 | `产品迭代` 首字 | 4 | 0 | 0 |
| 9 | 隐藏的 `-` | 33 | **0** | 21 |
| 9 | 换行符 | 35 | 21 | 21 |
| 10 | 隐藏的第一个 `*` | 36 | **21** | 42 |
| 10 | 可见的 `2` | 38 | 42 | 42 |
| 11 | 普通空行换行符 | 57 | 66 | 66 |
| 12 | 隐藏的 `-` | 58 | **66** | 87 |
| 12 | 换行符 | 60 | 87 | 87 |
| 13 | `主` | 61 | 110 | 110 |

可以直观看到：

```text
正确逻辑行          TextKit 当前实际分配

第 8 行正文    ──── Y=0
第 9 行 -     ──── Y=0    ← 被分配给上一行
第 9 行 \n    ──── Y=21

第 10 行 **   ──── Y=21   ← 同类问题
第 10 行正文  ──── Y=42

第 11 行 \n   ──── Y=66
第 12 行 -    ──── Y=66   ← 被分配给上一行
第 12 行 \n   ──── Y=87

第 13 行正文  ──── Y=110
```

这证明当前实现存在稳定可复现的**跨段落字形归属错位**。

### 更关键的实验：零长度选区矩形

通过 `NSLayoutManager` 查询零长度字符范围对应的矩形，结果如下。

| 查询位置 | 原始索引 | 当前返回 `(X,Y)` | 应在的位置 |
|---|---:|---|---|
| 第 8 行末尾 | 32 | `(359.47,0)` | 第 8 行末尾 |
| 第 9 行内容起点 | 35 | **`(359.47,0)`** | 第 9 行缩进处 |
| 第 11 行空行 | 57 | `(5,66)` | 第 11 行行首 |
| 第 12 行内容起点 | 60 | **`(5,66)`** | 第 12 行缩进处 |

这两个坐标与截图中的光标位置高度吻合。

需要注意，这里测量的是 TextKit 返回的零长度范围矩形，尚未直接捕获应用最终调用 `drawInsertionPoint` 的矩形。但它已经能够解释两张截图的关键现象。

---

## 2.5 Bug 1：为什么出现 `|•`，下方还多出一行？

**根因可信度：高，排版层已复现。**

### 第一步：圆点被画到了第 11 行

`LiveMarkdownLayout.swift:226–236`

```swift
guard let frag = firstVisibleLineFragmentRect(
    for: line,
    container: container
) else { continue }

let x = origin.x + CGFloat(level) * 14 + 7
```

第 12 行是空列表，`firstNonHiddenLocation` 返回 58。

实际查询得到：

```text
glyph(58) → Y=66
```

这个位置属于第 11 行。

因此，第 12 行的蓝色圆点提前了一行。

### 第二步：光标显示在圆点左边

第 11 行是普通空段落，默认文本起点是：

```text
X = 5
```

而第 12 行的圆点绘制起点是：

```text
X = 7
```

圆点直径约为 `4.5 pt`。

因此实际视觉很容易变成：

```text
X=5  X=7
 |    •
```

与图 1 的 `|•` 一致。

当前列表段落已经设置了 `firstLineHeadIndent = 20`，但光标对应的几何位置落在了上一段普通空行，所以这个缩进无法解决问题。

### 第三步：下方出现空白行

原本应该承载圆点的第 12 行没有消失。

它的换行符仍然正常占据：

```text
Y=87
```

因此画面变成：

```text
第 10 行   2. 产品专员（产品评测与测试）
第 11 行   |•              ← 第 12 行的圆点提前绘制
第 12 行                   ← 第 12 行真实排版空间仍然存在
第 13 行   主要协助项目负责人……
```

**这行空白来自真实存在的排版行与错位的圆点组合。没有证据表明编辑器额外插入了换行符。**

修复时必须保留原始第 11 行，不能通过删除空行掩盖排版问题。

---

## 2.6 Bug 2：为什么没有圆点，点击后光标跑到上一行末尾？

**根因可信度：高，排版层已复现。**

第 9 行的计算过程完全类似。

```text
lineRange    = {33,2}
contentStart = 35
fallback     = 33
```

隐藏的 `-` 所属排版行：

```text
glyph(33) → Y=0
```

与第 8 行相同。

### 圆点为什么不见了？

因为第 8 行本身也是列表项。

两个圆点都使用相同的层级、横坐标和排版行，结果发生了重叠。

```text
第 8 行  • 产品迭代：……  ← 两个圆点可能重叠
第 9 行                    ← 没有独立圆点
第 10 行 2. 产品专员……
```

在较窄的窗口中，如果第 8 行发生软换行，第 9 行圆点还可能错误地出现在第 8 行最后一个视觉行上。

### 光标为什么跑到上一行末尾？

实际测量得到：

```text
第 8 行末尾，索引 32 → (359.47,0)
第 9 行内容，索引 35 → (359.47,0)
```

两个逻辑位置具有完全相同的零长度范围矩形。

另外，在第 9 行进行 TextKit 字符命中测试时，布局层可以返回正确索引 `35`。

这意味着：

> 即使用户已经点击到了第 9 行，并且底层字符索引正确，光标依然有可能画在第 8 行末尾。

因此，后续修复不能仅靠重写鼠标点击返回值。必须同时解决字形布局、插入点映射和最终光标几何位置。

还有一个需要真实应用核实的细节：截图中光标显示在上一行，并不能证明下一次输入一定写入上一行。需要同步记录 `selectedRange()` 和输入后的原始字符串。

---

# 三、TextKit 1 隐藏机制专项审计

## 3.1 `.null` 的根本限制

当前实现隐含了以下三个假设。

| 当前假设 | 实际情况 |
|---|---|
| 隐藏字符仍然属于原来的逻辑行 | 已通过实验发现可能归属上一排版行 |
| `glyphIndexForCharacter` 能找到正确的视觉位置 | 可以找到关联字形，但该字形的排版位置可能错误 |
| 字符索引正确就能保证光标坐标正确 | 已发现逻辑索引不同、零长度矩形完全相同 |

建议前端明确区分四个概念：

| 概念 | 含义 |
|---|---|
| Char Index | 原始 Markdown 的 UTF-16 字符位置 |
| Glyph Index | TextKit 生成的字形位置 |
| Line Fragment | 实际排版后的视觉行，包含软换行 |
| Insertion Point | 用户能够放置光标的插入位置 |

在普通英文纯文本中，这几者常常表现得很接近。

在 Markdown 折叠、中文、组合字符、Emoji、连字以及软换行场景中，它们必须分别处理。

---

## 3.2 各类隐藏语法实际风险

我额外构造了多组以 `A\n` 开头的测试输入，用于检查隐藏语法是否跨行。

| 输入 | 当前 `.null` 结果 | 影响 |
|---|---|---|
| `A\n- \nB` | 前缀归属上一行 | 空列表圆点和光标错位 |
| `A\n- [ ] \nB` | 前缀归属上一行 | 复选框可能错位、误点 |
| `A\n> \nB` | 前缀归属上一行 | 引用竖条可能错误 |
| `A\n# \nB` | 非激活状态下前缀归属上一行 | 标题点击和显露跳动 |
| `A\n---\nB` | 整行隐藏字符归属上一行 | 水平线可能覆盖上一行 |
| 以 `A\n` 开头的三反引号围栏 | 隐藏围栏归属上一行 | 代码卡片顶部、底部错误 |
| `A\n- **bold**\nB` | 列表标记与开头粗体标记归属上一行 | 行首插入点错误 |
| `A\n- `，末尾无换行 | 隐藏字符归属上一行 | EOF 空列表光标错误 |
| 单独的 `- ` | 本次实验仍在首行 | 说明问题与前置段落有关 |

### 为什么 `- **bold**` 看起来经常正常？

`firstNonHiddenLocation` 会跳过隐藏的 `**`，成功找到可见的 `b`，所以圆点通常能够正确绘制。

但实验发现：

```text
可见的 b 所属视觉行正确
b 前面的零长度插入矩形仍可能位于上一行末尾
```

因此，**圆点正确并不代表行首光标正确。**

---

## 3.3 仅改 `fullLineRange` 能否解决？

不能。

我对现场文本分别使用原有 `lineRange` 和包含换行符的 `fullLineRange` 设置段落样式。

| 容器宽度 | 段落样式范围 | 第 9 行隐藏字形 Y | 第 9 行应在 Y | 第 12 行隐藏字形 Y | 第 12 行应在 Y |
|---:|---|---:|---:|---:|---:|
| 160 | `lineRange` | 42 | 63 | 129 | 150 |
| 160 | `fullLineRange` | 42 | 63 | 129 | 150 |
| 320 | `lineRange` | 21 | 42 | 87 | 108 |
| 320 | `fullLineRange` | 21 | 42 | 87 | 108 |
| 560 | `lineRange` | 0 | 21 | 66 | 87 |
| 560 | `fullLineRange` | 0 | 21 | 66 | 87 |

结果完全一致。

原因之一是 `NSTextStorage` 具备段落属性自动修正机制。本次实验中，虽然项目只给内容部分添加段落样式，换行符最终也取得了对应的缩进属性。

所以：

- 改用 `fullLineRange` 依然值得做，可以明确段落样式覆盖范围。
- 它能改善空代码行、连续空段落和样式规则的一致性。
- **它无法单独解决这两个线上 Bug。**

---

# 四、完整缺陷清单

以下分级依据实际风险。

- **P0 严重**：核心编辑位置错误、内容覆盖、潜在数据损坏。
- **P1 重要**：常用编辑行为错误、明显视觉异常、输入法和状态一致性问题。
- **P2 改进**：复杂语法兼容、可维护性、性能优化与体验完善。

其中标记为“待实测”的项目，表示已经发现明确的代码风险，但尚未验证其在完整应用中的最终表现。

为便于阅读，下文采用文件简称。

| 简称 | 文件 |
|---|---|
| Parser | `LiveMarkdownParser.swift` |
| Ops | `LiveMarkdownEditorOps.swift` |
| Layout | `LiveMarkdownLayout.swift` |
| Styler | `LiveMarkdownStyler.swift` |
| Editor | `NativeMarkdownEditor.swift` |
| Workspace | `NotesWorkspaceView.swift` |

---

## 4.1 P0 严重问题

### P0-01　空列表、空任务和空引用的视觉位置跨行

**位置**

- Layout `53–75、226–245、290–324`
- Styler `145–157、179–185`

**复现**

```markdown
- 上一条
- 
下一段
```

点击第二行，或将其替换为空任务、空引用。

**根因**

`.null` 使隐藏前缀可能被分配到上一视觉行。空内容又让装饰定位函数回退到隐藏字符。

**修复**

1. 替换行首语法隐藏机制。
2. 使用明确的段落锚点。
3. 有换行符的空语法行优先使用本行换行符定位。
4. EOF 单独处理。
5. 圆点、复选框、命中检测共用同一套几何计算。

**状态：已通过真实 TextKit 排版复现。**

---

### P0-02　光标位置与实际字符位置缺少统一映射

**位置**

- Editor `281–320、341–377`
- Layout `30–91`
- Ops `17–73`

**复现**

```markdown
普通段落
- **产品管理**：内容
- 
- [ ] 
```

分别执行：

- 点击圆点右侧。
- 点击第一个粗体字前面。
- 从上一行按右方向键进入下一行。
- 在空项中输入中文或按回车。

**根因**

当前没有统一处理：

- 隐藏列表前缀内部的插入点。
- 隐藏内联标记的左右边界。
- 归属于其他视觉行的零长度选区矩形。
- 前缀与行内标记连续隐藏的情况。

`mouseDown` 最终直接交给 `super`，普通字符输入也没有统一的前置位置校验。

**影响**

可能出现：

- 光标显示在上一行，实际修改下一行。
- 光标停留在隐藏字符内部。
- 输入内容插入 `- ` 之前。
- 对错误位置执行智能换行或退格。
- 一次方向键操作没有可见移动。

**修复**

增加统一的 `MarkdownSelectionResolver`，分别处理鼠标、方向键、输入前校验与选区边界；保留源码模式的原始字符访问能力。

**状态：几何错误已复现，具体键盘行为待真实 NSTextView 验证。**

---

### P0-03　AI 智能命名可能覆盖用户刚输入的正文

**位置**

- Workspace `141–152、182–186`
- `AppStore+Workspace.swift:103–113、124–147`
- `SQLiteRepositories.swift:53–59`

**复现**

1. 打开一篇笔记，正文为 A。
2. 点击 AI 智能命名。
3. 等待返回期间，继续输入正文 B。
4. AI 返回标题。

当前代码先捕获旧笔记：

```swift
guard let note = notes.first(where: { $0.id == id }) else {
    return
}
```

异步完成后：

```swift
var updated = note
updated.title = meta.title
self.updateNote(updated)
```

这里的 `note` 仍然是发起请求时的快照。

因此结果可能为：

```text
请求开始       正文 A
用户继续编辑   正文 A+B
AI 请求返回    使用旧快照 A 修改标题
最终保存       正文 A
```

`SQLiteNoteStore.upsert` 会整体覆盖 `payload`，数据库层没有字段合并保护。

**修复**

AI 返回时重新按 ID 获取最新笔记，只更新允许修改的字段：

- `title`
- `groupName`

同时检查请求版本、笔记是否存在，以及用户是否已手动修改标题。

**状态：源码调用链确认，未发起真实 AI 请求。**

---

### P0-04　已删除笔记可能被旧绑定或异步回调重新插入

**位置**

- Workspace `26–34`
- `AppStore+Workspace.swift:103–121、135–147`
- `AppStore.swift:217–258`

**复现**

1. 对笔记 A 发起智能命名。
2. 删除笔记 A。
3. 在异步请求结束前切换到笔记 B。
4. 等待 A 的请求返回。
5. 再尝试撤销删除。

`updateNote` 当前具有以下行为：

```swift
if let idx = notes.firstIndex(where: { $0.id == modified.id }) {
    notes[idx] = modified
} else {
    notes.insert(modified, at: 0)
}
```

不存在的笔记会被自动重新插入。

与此同时，`undoPendingDeletion()` 恢复笔记时也直接执行：

```swift
notes.insert(item, at: targetIndex)
```

没有检查相同 ID 是否已存在。

**潜在结果**

- 已删除笔记重新出现。
- 撤销删除后出现重复 ID。
- 列表状态与 SQLite 最终状态不一致。
- SwiftUI `ForEach` 遇到重复身份。

**修复**

明确区分创建、更新、恢复三种操作。普通更新必须要求笔记存在，删除后取消或拒绝该笔记的旧请求，恢复时增加 ID 去重。

**状态：源码确认存在可达路径。**

---

### P0-05　编辑操作可能产生超出文本长度的选区

**位置**

- Ops `100–116、131–143`
- Editor `150–164、419–425`

**复现一**

全文内容：

```markdown
# 标题
```

全选后按 `⌘1` 取消标题。

原始范围：

```text
selection = {0,4}
```

删除 `# ` 后文本只剩两个 UTF-16 字符，但代码返回：

```text
selectedRange = {0,4}
```

**复现二**

全选：

```markdown
  - 内容
```

执行 `Shift+Tab`，删除两个空格后，选区长度仍使用原值。

**复现三**

外部同步把长文本替换成短文本。

```swift
if previousSelection.location <= newLength {
    textView.setSelectedRange(previousSelection)
}
```

这里只检查了起点，没有检查结束位置。

**影响**

可能出现选区截断、错误选择、AppKit 范围异常。是否触发崩溃取决于具体 API 和运行环境，尚未实际触发验证。

**修复**

所有编辑操作统一映射选区的两个端点，并保证：

```swift
0 <= selection.location
NSMaxRange(selection) <= newTextUTF16Length
```

不能只调整 `location`，也不能依赖 AppKit 自动修正非法范围。

---

## 4.2 P1 重要问题：光标、点击与选区

| 编号 | 文件与行号 | 复现方式 | 根因与修复建议 |
|---|---|---|---|
| P1-01 | Layout `304–345` | 点击末尾无换行的 `A\n- ` | 有效的隐藏 glyph 索引仍可能属于上一行，现有 `extraLineFragmentRect` 回退不会触发。单独设计 EOF 锚点 |
| P1-02 | Layout `276–282、338–345` | 在段落后输入 `---` 并移开光标 | 水平线使用整行第一个隐藏字符定位，可能覆盖上一行。采用逻辑行锚点 |
| P1-03 | Layout `151–165、338–345` | 段落后插入代码围栏 | 开闭围栏都依赖行首字形，容易使代码卡片上下边界错位。按实际代码段视觉行计算 |
| P1-04 | Editor `281–300、341–377` | 在列表或链接首尾连续按方向键 | 缺少隐藏范围导航策略。使用移动方向及原生移动结果归一化，避免停留在不可见位置 |
| P1-05 | Editor `202–225` | 从普通行逐渐拖选到下一行粗体、链接、围栏 | 缓存只检查选区起始行。应覆盖完整选区涉及的显露状态 |
| P1-06 | Editor `428–432` | ⌘点击链接最后一个字符右半部分或链接附近空白 | 使用插入点索引查询链接，可能命中后一个字符，也可能命中最近链接。增加实际文字矩形检测 |
| P1-07 | Editor `281–288` | 双击复选框、Shift 点击、拖选起点落在复选框 | 未判断 `clickCount`、修饰键和拖动意图。区分普通勾选与文本选择 |
| P1-08 | Editor `285–288、419–425` | 在其他位置编辑时点击复选框 | `restoreSelection:false` 没有显式保存旧选区。勾选是等长替换，可主动保留当前选区及滚动位置 |
| P1-09 | Layout `77–91` | 长链接、长中英文混排、窄窗口软换行 | 对所有隐藏符号前后禁止按词换行，覆盖范围过宽。仅对结构前缀与首个内容的必要边界限制 |
| P1-10 | Editor `118–125、281–300` | 拖选、双击选词、三击选行后复制 | 默认选区不了解折叠语法与可见内容的映射。明确语义选区与原文选区规则，保留原生选择交互 |

### 方向键专项判断

| 操作 | 当前处理 | 审计判断 |
|---|---|---|
| `← / →` | NSTextView 默认处理 | 可能产生无视觉移动或跨隐藏范围定位异常 |
| `↑ / ↓` | NSTextView 默认处理 | 空语法行、折叠前缀对应的视觉行可能错误 |
| `Home / End` | 系统默认处理 | 需保留 macOS 原生滚动或移动语义 |
| `⌘← / ⌘→` | 系统默认处理 | 可能进入 Markdown 行首语法前缀 |
| `⌥← / ⌥→` | 系统默认分词 | URL、星号等符号可能影响分词停靠位置 |
| `Shift + 方向键` | 系统默认选区扩展 | 可能出现视觉选区和原始范围不一致 |
| `⌘A` | 系统默认全选 | 原始字符串保留，原则上可完整复制 |
| `⌘C / X / V` | 系统纯文本操作 | 全文复制基础正确，局部边界和跨行选择需实测 |

当前没有证据证明每一种方向键操作都必然失败。

但从已测出的同坐标多索引、跨排版行插入点来看，现有实现无法保证这些操作稳定。

---

## 4.3 P1 重要问题：编辑操作

### P1-11　行首和隐藏前缀内部按回车会破坏结构

**位置：Ops `17–58`**

当前 `smartNewline` 在识别出列表之后，直接在传入位置插入续行前缀。

例如：

```text
原始内容    - 内容
光标索引    0
```

可能得到：

```text
\n- - 内容
```

光标在 `-` 与空格之间时，也可能拆断已有前缀。

**修复**

建立明确的回车行为矩阵。

| 光标位置 | 推荐行为 |
|---|---|
| 隐藏前缀内部 | 先归一化到合法内容位置 |
| 非空列表内容起点 | 在当前项之前创建同级空项，保留原内容结构 |
| 内容中间 | 拆分为同级列表项 |
| 内容末尾 | 创建新的同级列表项 |
| 空列表 | 退出当前列表层级 |
| 空的多级列表 | 建议先退出一级，具体行为按产品定义 |
| 中文候选期间 | 交给输入法确认候选 |

---

### P1-12　智能回车丢失原始缩进和语法风格

**位置：Ops `28–54`**

现有续行：

```swift
String(repeating: " ", count: indent)
```

会把 Tab 转换成空格。

另外：

- `* [x] 内容` 续行固定变成 `- [ ] `。
- `+ [ ] 内容` 同样变成 `- [ ] `。
- 缩进引用 `  > 内容` 续行固定变成 `> `。
- `009. 内容` 续行变成 `10. `。
- 嵌套引用 `> > 内容` 只识别一层。

**修复**

解析结果额外保留原始缩进字符串、列表符号、编号格式和引用层级。续行仅修改应当变化的字段。

---

### P1-13　空内容退出列表后可能残留空白

**位置：Ops `23–30、35–45、49–52`**

例如：

```text
"-     "
```

判断时 `trimmingCharacters` 会将额外空格视为空内容。

实际删除时只删除 `markerRange`，剩余空格仍在正文中。

**修复**

空内容退出时按产品规则删除结构标记及尾部无意义空白，保留换行符和必要的上级缩进。

---

### P1-14　智能退格没有覆盖行内隐藏标记和标题

**位置：Ops `62–73`，Editor `351–359`**

当前条件：

```swift
$0.contentStart == location
```

对于：

```markdown
- **内容**
```

存在两个不同起点：

```text
结构内容起点 = 2
可见内容起点 = 4
```

当光标处于可见文字之前时，未必满足 `location == 2`。

而且标题 `# ` 并不在 `smartBackspace` 支持范围内。

**修复**

同时区分：

- `contentStart`
- `firstVisibleContentStart`
- 当前正在显露的行内标记

列表前缀退出、删除内联格式和删除普通字符应分别定义。

---

### P1-15　`deleteForward` 与跨行删除缺少结构策略

**位置：Editor `351–359`**

只重写了 `deleteBackward`。

以下情况全部交由系统：

- 在上一段末尾按 Delete。
- 向前删除下一列表项的隐藏前缀。
- 从普通段落选到列表内容中间后删除。
- 从一个链接中间选到另一个链接中间后删除。

可能生成残缺 Markdown，或者在视觉上只删除一个字符，实际破坏整个列表格式。

**建议**

保留原生文本编辑的基本行为，但对跨越折叠结构边界的删除统一计算安全替换区间。用户主动选中的原始语法应允许删除，不能强制恢复所有格式。

---

### P1-16　多行 Tab / Shift+Tab 实际只处理第一行

**位置：Ops `119–144`，Editor `361–377`**

复现：

```markdown
- 第一项
- 第二项
- 第三项
```

全选后按 Tab。

当前通过：

```swift
doc.lines.first(where: ...)
```

只找到起始行，其余选中行没有参与缩进。

Shift+Tab 还仅识别最多两个 ASCII 空格，不识别已有 Tab。

**修复**

1. 计算所有与选区相交的逻辑行。
2. 识别选择结束点刚好位于下一行起点的情况。
3. 逐行计算缩进修改。
4. 合成为一次编辑事务。
5. 重新映射完整选区。

空列表和空任务行也必须参与。

---

### P1-17　格式快捷键与 Markdown 语义不一致

**位置：Ops `76–98`，Editor `379–415`**

| 快捷键 | 现状 | 风险 |
|---|---|---|
| `⌘B` | 前后加 `**` | 空选区生成 `****`，独立成行时会命中水平线规则 |
| `⌘I` | 前后加 `*` | 与已有粗体、粗斜体边界可能冲突 |
| `⌘E` | 前后加单反引号 | 选中文字本身含反引号时可能错误闭合 |
| `⌘K` | 前后加 `[`、`](https://)` | 无法正确识别已存在的真实 URL，重复操作可能产生嵌套链接 |
| `⌘1–3` | 修改第一行标题 | 多行选择只处理第一行，选区可能越界 |
| `⌘0` | 删除标题前缀 | 普通段落上仍可能提交无意义编辑 |
| `⌘⇧S` | 前后加 `~~` | 跨行选择与单行解析规则不匹配 |

尤其是 `toggleWrap`，当前只检查选区外面是否恰好存在指定字符串。

例如选中：

```markdown
**粗体**
```

整个带标记字符串后按 `⌘B`，可能得到：

```markdown
****粗体****
```

而用户通常期待解除粗体。

**修复**

结合解析结果识别：

- 仅选中内容。
- 选中完整语法。
- 空选区位于已有 span。
- 跨行选择。
- 已经存在的链接或行内代码。

对跨行行内格式逐行处理，或者明确限制为单行操作。

---

### P1-18　`applyEdit` 可能触发重复排版和中间选区状态

**位置：Editor `191–245、419–425`**

现有流程：

```swift
shouldChangeText(...)
textStorage?.replaceCharacters(...)
didChangeText()
setSelectedRange(edit.selectedRange)
```

潜在事件顺序：

```text
替换原文
    ↓
didChangeText()
    ↓
textDidChange
    ↓
restyle(force: true)
    ↓
setSelectedRange
    ↓
textViewDidChangeSelection
    ↓
restyle(force: false)
```

若最终选区使激活行或激活 span 发生变化，可能在一次编辑中执行两轮样式处理。

需要明确：

- 确实存在重复处理路径。
- 缓存可能挡住第二次处理。
- 尚不能断言每次编辑都会完整执行两次。
- 当前使用了 `shouldChangeText`、`didChangeText`、`allowsUndo`，因此不能直接判断 Undo 完全失效。

**建议**

建立统一的编辑事务，在事务内部完成：

1. 校验替换范围。
2. 调用 `shouldChangeText`。
3. 替换原文。
4. 设置合法的最终选区。
5. 通知 `didChangeText`。
6. 合并中间通知。
7. 按最终状态更新一次样式与绑定。

Undo 通过原生编辑协议进行验证，避免额外重复注册相同的撤销操作。

---

## 4.4 P1 重要问题：样式、缓存与输入法

### P1-19　全文重置 `typingAttributes` 可能导致输入样式跳动

**位置：Styler `23–29、39–50`**

每次样式应用都会执行：

```swift
let baseAttrs = defaultTypingAttributes
textView.typingAttributes = baseAttrs
storage.setAttributes(baseAttrs, range: fullRange)
```

随后再逐行添加标题、列表、引用和代码属性。

这里要区分两件事：

- `setAttributes` 重置现有文字属性。
- `typingAttributes = baseAttrs` 主动重置未来输入使用的属性。

当前代码没有在样式完成后，根据最终插入位置重新计算专属 `typingAttributes`。

可能出现：

| 场景 | 风险 |
|---|---|
| 空列表继续输入 | 光标或首个字符短暂采用普通段落缩进 |
| 标题末尾继续输入 | 光标高度或初始字号不一致 |
| 空代码行输入 | 先显示正文样式，再切到等宽字体 |
| 空引用输入 | 颜色与缩进短暂变化 |
| 中文组合输入 | 候选位置及 marked text 继承属性不稳定 |

实际跳动幅度仍需真实 NSTextView 验证。

**修复**

按当前段落和合法插入位置生成 `typingAttributes`，并明确剔除：

- `.liveMarkdownHidden`
- 透明前景色
- 不应继承的链接属性
- 不应继承的删除线
- 临时装饰标签

---

### P1-20　跨行选区的缓存签名不完整

**位置：Editor `202–225`，Styler `309–321`**

当前缓存：

```swift
activeLineIdx
activeSpanSig
```

其中 `activeSpanSig` 只计算选区起始行的 span。

复现：

```markdown
第一行普通文本
第二行 **粗体**
第三行 [链接](https://example.com)
```

从第一行开始拖选。

当选区扩展到第二行、第三行时：

```text
activeLineIdx = 0
activeSpanSig = ""
```

与之前可能完全相同，导致：

```swift
return
```

样式引擎没有机会重新计算后续行的显露状态，`layoutManager.activeSelection` 也可能停留在旧选区。

**修复**

签名应至少覆盖：

- 当前文档版本。
- 源码模式。
- 起止逻辑行。
- 受影响的块级显露状态。
- 所有实际显露的 span ID。

同一行切换两个不同 span，当前签名一般可以识别；真正明确存在缺口的是跨行选区及缓存直接返回后的布局状态同步。

---

### P1-21　物理键码直通错误覆盖非 US 键盘

**位置：Editor `303–339`，Ops `163–201`**

例如：

```swift
case 27 where noMods: return "-"
case 20 where shiftOnly: return "#"
case 28 where shiftOnly: return "*"
```

这些映射采用 US 键盘的物理位置假设。

当前没有检查：

- 活动输入源。
- 当前键盘布局。
- 当前是否实际处于中文输入环境。
- 选区是否为空。
- 是否处于代码块或源码模式。

因此英文、其他键盘布局、部分中文输入法符号行为都可能被强制转换。

**建议处理矩阵**

| 场景 | 当前行为 | 推荐行为 |
|---|---|---|
| 微信输入法行首按 `-` | 直通 | 保留经过验证的直通 |
| 英文 US 键盘 | 同样直通 | 优先系统正常输入 |
| 非 US 键盘 | 仍按 US 物理位置映射 | 根据实际布局决定 |
| 正文中输入 `-` | 通常放行 | 保留 |
| `1.` 后输入空格 | 直通 | 保留，与解析器编号规则统一 |
| `- ` 后再次按 `-` | 当前放行 | 行为合理，避免误吞正文符号 |
| 非空选区按符号键 | 可能直接替换 | 优先原生替换，按必要场景单独处理 |
| Command / Control / Option | 当前大部分放行 | 保留 |
| `hasMarkedText() == true` | `keyDown` 放行 | 扩展到所有自定义编辑入口 |
| 代码块内 | 仍可能直通 | 建议使用原生输入 |
| 源码模式 | 仍可能直通 | 明确源码模式的输入规则 |

额外发现：

- `+` 列表没有对应的物理键直通。
- `+ [` 可以直通，但 `+ [x]` 的后续规则不完整。
- 有序列表解析最多支持六位数字，直通空格的规则最多支持五位数字。
- `.isNumber` 与解析器仅识别 ASCII 数字的范围不一致。

---

### P1-22　中文组合输入保护不完整

**位置：Editor `142–168、191–194、234–245、281–318、379–425`**

现有代码已经对以下入口做了保护：

- `keyDown`
- `insertNewline`
- `deleteBackward`
- `insertTab`
- `restyle`
- 文本变化通知

这一部分方向正确。

仍然存在以下漏点：

| 入口 | 问题 |
|---|---|
| `performKeyEquivalent` | 没有检查 `hasMarkedText()` |
| 点击复选框 | 组合期间仍可能直接改写 storage |
| 切换笔记 | `switchedNote` 可以绕过 marked text 判断 |
| 切换源码模式 | 可能提前更新 `lastSourceMode`，实际 restyle 被跳过 |
| 外部正文变化 | 组合期间跳过同步，缺少明确的待处理状态 |

**潜在影响**

- 拼音候选丢失。
- 尚未提交的中文被切换笔记覆盖。
- 新旧笔记内容混入错误绑定。
- 源码按钮状态与实际显示模式暂时不一致。

**建议**

将组合输入保护提升为整个编辑器的统一规则。组合期间不重建全文属性、不主动改写选区、不跨笔记覆盖正文。组合结束时重新核对待同步内容与模式。

---

### P1-23　切换笔记时 Undo 和编辑状态没有明确隔离

**位置：Editor `118–119、142–168`，Workspace `182–186`**

切换笔记时复用同一个 NSTextView：

```swift
textView.string = text
textView.setSelectedRange(NSRange(location: 0, length: 0))
textView.scrollToBeginningOfDocument(nil)
```

当前代码显式重置了光标和滚动位置，但没有显式管理：

- 每篇笔记的 Undo 历史。
- 上次光标位置。
- 上次滚动位置。
- 尚未完成的输入法组合。
- 尚未完成的编辑事务。

**需要重点实测**

笔记 A 输入文字，切换至笔记 B 后按 `⌘Z`，确认是否可能影响 B 或恢复 A 的内容。

当前不能仅凭源码认定必然串 Undo，因为 AppKit 对程序化替换文本也有内部行为。

**修复**

按 `noteID` 隔离编辑会话和撤销管理器，或切换笔记时明确清理当前编辑器所属的撤销记录。避免误清窗口中其他功能的 Undo。

---

### P1-24　每次输入都异步保存完整笔记，错误被直接吞掉

**位置**

- Editor `234–238`
- Workspace `26–34`
- `AppStore+Workspace.swift:103–113`
- `SQLiteRepositories.swift:53–59`

每次提交文本：

```text
textDidChange
→ parent.text
→ Binding
→ store.updateNote
→ Task
→ SQLite upsert 整篇笔记
```

当前使用：

```swift
Task { try? await services.noteStore.upsert(toSave) }
```

问题包括：

- 输入频繁时产生大量保存任务。
- 每次需要序列化完整笔记。
- 没有向用户暴露保存失败。
- 缺少明确的版本控制与退出前保存完成保证。

SQLite actor 能够串行处理访问，但不能据此证明所有异步提交都具有业务层所需的最新版本保证。

**修复**

建议按笔记 ID 建立有版本号的合并保存队列，输入时更新内存状态，短时间合并写盘；切换笔记、关闭工作台和应用退出时执行必要的最终保存。

---

# 五、Markdown 词法解析器专项审计

## 5.1 末尾空行确实缺失

**位置：Parser `74–83、148–150`**

Foundation 真实枚举结果：

| 输入 | `.byLines` 实际枚举行数 | 编辑器逻辑行数 |
|---|---:|---:|
| `""` | 0 | 1 |
| `"abc"` | 1 | 1 |
| `"abc\n"` | 1 | 2 |
| `"- \n"` | 1 | 2 |
| `"\n\n"` | 2 | 3 |
| `"abc\r\n"` | 1 | 2 |
| 开围栏后连续两个换行 | 2 | 3 |

对于 `"abc\n"`：

```text
enumerateSubstrings → {0,3}
lineRange(for: EOF) → {4,0}
```

末尾的新空行确实存在于 TextKit 编辑语义里，但当前解析结果中没有对应 `MarkdownLineInfo`。

### P1-25　EOF 缺少逻辑行模型

影响包括：

- 末尾回车后 `activeLineIdx` 可能为 `nil`。
- 空代码块末尾无法保持 `.codeBody` 状态。
- 末尾空行的 typing attributes 缺少明确来源。
- 当前光标位置与解析行数组不完全对应。

需要特别说明：

**普通非空列表按回车自动生成的 `\n- ` 仍然能被解析。**

因为自动续行已经插入新的列表前缀，所以新行不是零长度行。不能把所有列表回车问题都归因于 `.byLines`。

**修复**

解析完成后补充必要的 EOF 虚拟逻辑行。

```text
lineRange     = {textLength,0}
fullLineRange = {textLength,0}
contentStart  = textLength
```

如果仍处于未闭合代码块，则其类型应当是 `.codeBody`。

该行只存在于解析模型中，不向原始 Markdown 追加任何字符。

---

## 5.2 行内与块级语法缺陷

| 编号 | 优先级 | 位置 | 输入或操作 | 当前问题及修复建议 |
|---|---|---|---|---|
| P1-26 | P1 | Parser `260–352` | 粗体中包含行内代码 | 外层匹配后直接跳过整个范围，内部代码无法独立识别。使用支持嵌套的行内节点 |
| P1-27 | P1 | Parser `328–390` | `**粗体里含 *斜体***` | 对称分隔符搜索容易提前闭合或遗留星号。采用分隔符栈或有界递归 |
| P1-28 | P1 | Parser `266–349` | `\*文字\*`、转义反引号 | 未检查反斜杠转义，可能错误应用斜体、代码等样式 |
| P1-29 | P1 | Parser `294–317` | `[链接](https://a.com/a(b)c)` | 取第一个右括号作为 URL 终点，链接被截断。增加括号深度和转义处理 |
| P1-30 | P1 | Parser `87–113` | 代码块中出现三反引号加其他正文 | 只检查 `hasPrefix`，可能提前关闭代码块。记录围栏字符、长度及关闭条件 |
| P1-31 | P1 | Parser `204–227` | `- [x]`、`- [ ]` 行尾无空格 | 被当成普通列表项。若支持空任务，允许 `]` 后直接结束，并同步调整勾选后的选区计算 |
| P2-01 | P2 | Parser `269–291` | 不同长度的反引号组合 | 搜索相同字符串，不能严格保证关闭分隔符长度完全相同 |
| P2-02 | P2 | Parser `175–178、252–258` | 空文档按 `⌘B` 生成 `****` | 与水平分隔线规则冲突，需要编辑中的临时格式状态 |
| P2-03 | P2 | Parser `194–202` | `> > 嵌套引用` | 仅识别一层引用，缺少引用深度 |
| P2-04 | P2 | Parser `230–245` | 超长列表编号、`1)` | 当前只支持最多六位数字加 `. `，属于受限语法子集 |
| P2-05 | P2 | Parser `158–172、204–245` | 不同 Tab 与空格混合缩进 | 只记录列数，无法无损恢复原始缩进 |
| P2-06 | P2 | Parser `295–316` | 图片语法 `![描述](url)` | 可能把图片内部识别成普通链接，留下 `!`，应明确是否支持图片语法 |
| P2-07 | P2 | Parser `355–392` | 大量未闭合星号、方括号 | 多次向后搜索并创建子串，存在退化性能风险 |

### 中文全角标点判断

以下输入目前应区别对待。

| 输入 | 当前解析判断 |
|---|---|
| `- **产品迭代**：内容` | 正确识别为列表＋粗体 |
| `- **产品迭代**: 内容` | 正确识别 |
| `- 内容。` | 正常 |
| `－ 内容` | 全角减号，当前不识别 |
| `＃ 标题` | 全角井号，当前不识别 |
| `1。 内容` | 中文句号，当前不识别 |
| `1.　内容` | 全角空格，当前不识别 |

全角语法符号的支持属于产品策略。

建议默认保留用户原始字符，在明确的行首 Markdown 输入状态下提供可控的半角转换，避免全文自动替换导致正文被修改。

### 转义 `\-` 的特殊情况

当前行首 `\- 内容` 由于第一个字符是反斜杠，通常不会被识别为列表。

但是解析器没有完整的转义处理机制，因此反斜杠本身仍可能直接显示。不能据此认为现有解析器已经支持 Markdown 转义。

---

# 六、装饰绘制与 UI 交互审计

## 6.1 各类装饰风险

| 编号 | 优先级 | 装饰 | 文件行号 | 问题与建议 |
|---|---|---|---|---|
| P1-32 | P1 | 无序列表圆点 | Layout `226–242` | 空行锚点错误。改用统一段落首视觉行 |
| P1-33 | P1 | 任务复选框 | Layout `114–127、244–263、290–302` | 绘制与点击共用了同一错误几何位置，可能勾选错误任务。先修正布局，再复用同一矩形 |
| P1-34 | P1 | 引用竖条 | Layout `265–274、326–336` | 结尾直接使用 `lineRange.end - 1`，可能落在隐藏的闭合标记。使用首尾有效视觉行 |
| P1-35 | P1 | 代码块卡片 | Layout `130–186` | 末行只取第一个视觉行。未闭合代码块最后一行软换行时，卡片可能覆盖不全 |
| P1-36 | P1 | 水平分隔线 | Layout `276–282` | 整行隐藏后仍按第一字符定位，会产生跨行错位 |
| P2-08 | P2 | 行内代码胶囊 | Layout `189–213` | 已采用分片矩形绘制，方向正确。可见区域截断、相邻代码段和软换行仍需检查 |
| P2-09 | P2 | 标题内行内代码 | Styler `127–138、261–266` | 标题字号最高 18.5，行内代码固定 12，视觉比例偏小。按当前行基础字号计算 |
| P2-10 | P2 | 圆点与复选框垂直居中 | Layout `230–232、298–300` | 硬编码 `5.0` 和 `1.5`。不同字体、字号、行距下可能漂移，建议使用基线或实际文字区域 |
| P2-11 | P2 | 有序列表 | Styler `169–177` | 悬挂缩进固定为 18 pt，编号超过一定宽度后续行无法对齐。按实际编号宽度测量 |
| P2-12 | P2 | 多级列表 | Styler `145–155`，Layout `229、297` | 超过四级后视觉缩进全部相同，应明确限制或动态计算 |
| P2-13 | P2 | 源码模式 | Layout `105–110` | 切换源码后仍绘制代码块卡片。是否保留需统一产品定义 |
| P2-14 | P2 | 选区高亮 | Layout `96–110、166–168` | 先调用系统背景绘制，再叠加高不透明度代码卡片，可能削弱选区高亮。调整绘制层次并实测 |

## 6.2 滚动坐标是否存在明显错误？

当前代码：

```swift
let pt = convert(event.locationInWindow, from: nil)
```

并将 `textContainerOrigin` 传入复选框几何计算。

绘制时同样使用布局提供的 `origin`。

这套坐标转换总体方向正确，没有发现确定的重复减去滚动偏移的问题。

真正的主要风险来自：

1. 字形已经归属错误的视觉行。
2. 每次鼠标移动都会遍历全文任务项。
3. 布局刷新期间可能仍使用旧 `parsedDocument`。
4. 复选框额外扩大了 `5 pt` 点击范围。

不建议在没有进一步证据的情况下，额外手动叠加 `scrollView.contentView.bounds.origin`。这反而可能引入二次偏移。

---

## 6.3 `restoreSelection: false` 会不会导致未触发刷新？

**不会直接导致 `didChangeText()` 被跳过。**

当前：

```swift
textStorage?.replaceCharacters(...)
didChangeText()

if restoreSelection {
    setSelectedRange(edit.selectedRange)
}
```

`restoreSelection` 只控制最后的选区设置。

因此正常情况下勾选任务仍然会经过：

```text
didChangeText
→ textDidChange
→ restyle(force: true)
```

真正的问题是没有显式保持勾选前的选区。

建议将复选框操作定义为：

```text
保存原光标和选区
→ 等长替换 [ ] / [x]
→ 恢复原选区
→ 保持滚动位置
→ 更新样式
```

如果用户正在输入中文，应首先遵守组合输入保护规则。

---

# 七、性能与常驻资源审计

项目有极低 CPU、极低内存的目标。当前编辑器在短笔记中可能表现正常，但长笔记存在明显的扩展风险。

## 7.1 每次提交字符的处理成本

**位置**

- Editor `191–231、234–245`
- Styler `39–68`
- Parser `74–150`

当前可能发生：

```text
输入一个字符
    ↓
同步整篇笔记到 SwiftUI
    ↓
重新解析全文
    ↓
重建全文基础属性
    ↓
重新遍历全部行和 inline span
    ↓
invalidateGlyphs 全文
    ↓
invalidateLayout 全文
    ↓
触发重绘
    ↓
完整笔记 SQLite 保存
```

即使用户只修改了一个字符，也可能处理整篇笔记。

### P1-37　全文解析与全文重排

`restyle(force: true)` 会重新解析完整字符串。

`storage.setAttributes` 会重建全文基础属性。

随后又显式执行全文：

```swift
invalidateGlyphs(...)
invalidateLayout(...)
```

其中部分失效工作可能已经由 `NSTextStorage` 属性变更自动触发，存在重复失效风险。

**建议**

区分三种变化：

| 变化类型 | 推荐处理 |
|---|---|
| 仅移动光标 | 更新旧激活区域和新激活区域 |
| 修改普通段落 | 重解析、重设当前受影响段落 |
| 修改围栏、跨段落删除 | 从受影响位置向后解析，直到上下文状态重新稳定 |

---

### P1-38　鼠标移动遍历全文任务项

**位置：Editor `268–278`，Layout `114–127`**

每次 `mouseMoved` 都会调用：

```swift
for line in parsedDocument.lines
```

然后为候选任务计算字形和行矩形。

当笔记包含大量任务时，即使光标只在窗口内移动，也会持续产生查询成本。

**修复**

按当前可见范围缓存任务矩形，鼠标移动只查询可见任务；缓存随布局、宽度、字体和文档版本变化失效。

---

### P1-39　每次背景绘制都重新组织所有代码块

**位置：Layout `130–156、216–224`**

`drawCodeBlocks` 每次重绘重新遍历全文并构建字典。

`drawLineDecorations` 也会再次遍历全文。

**修复**

将代码块区间、装饰行索引存入文档布局快照。绘制时通过可见字符范围查找交集，避免每一帧重新扫描完整笔记。

---

### P2-15　Glyph 回调重复查询属性并创建数组

**位置：Layout `42–74`**

当前先扫描一次检查是否存在隐藏属性，再复制 glyph 和 property 数组，再重复查询隐藏属性。

这对普通短段落影响有限，对包含大量 Markdown 符号的长文档会增加分配与属性查找。

**建议**

缓存隐藏范围，减少逐字属性查询，保持 Glyph 回调只承担字形映射职责。

以上性能问题属于源码复杂度和架构风险判断，本次没有运行性能基准，因此不提供未经测量的 CPU、耗时或内存数据。

---

# 八、推荐的架构级修复方案

## 8.1 不同隐藏方案对比

| 方案 | 零宽效果 | 空语法行稳定性 | 光标支持 | 实现成本 | 推荐度 |
|---|---|---|---|---|---|
| 继续 `.null`＋局部补丁 | 好 | 差 | 大量特殊处理 | 初期低、长期高 | ★★ |
| 极小字号＋透明文字 | 近似零宽 | 一般 | 仍有隐藏停靠位置 | 低 | ★★ |
| 普通字号＋透明文字 | 保留宽度 | 较好 | 相对自然 | 低 | ★★ |
| `.null`＋保留透明空格 | 部分零宽 | 一般 | 仍可能跨行 | 中 | ★★ |
| `setNotShownAttribute` | 不保证零宽 | 不确定 | 需额外处理 | 中 | ★★ |
| 自定义 `NSGlyphGenerator` | 可控 | 可设计 | 复杂 | 高 | ★ |
| `NSTextAttachment` 替换标记 | 可控 | 较好 | 需要源文映射 | 高 | ★★ |
| `.controlCharacter + .zeroAdvancement`＋位置归一化 | 好 | 本次实验良好 | 可统一控制 | 中 | **★★★★★** |
| 独立显示文本＋完整源码双向映射 | 最灵活 | 可控 | 需要自行维护 | 很高 | ★★★ |

`NSGlyphGenerator` 在本机 SDK 头文件中已经明确标记为不推荐继续使用的旧接口，新方案应优先使用 `NSLayoutManagerDelegate`。

---

## 8.2 推荐方案的真实对照实验

建议将当前：

```swift
mutableGlyphs[i] = 0
mutableProps[i] = .null
```

替换为基于控制字形的方案：

```swift
mutableGlyphs[i] = 0
mutableProps[i] = .controlCharacter
```

并对 Markdown 隐藏字符返回：

```swift
.zeroAdvancement
```

使用 `NSLayoutManagerDelegate` 的：

```swift
layoutManager(
    _:shouldUse:forControlCharacterAt:
)
```

具体 Swift 参数签名以项目实际 SDK 导入结果为准。

同时保留换行符、普通 Tab 和其他真实控制字符原有的系统行为。

Apple 的 [zeroAdvancement 文档](https://developer.apple.com/documentation/appkit/nslayoutmanager/controlcharacteraction/zeroadvancement) 说明，这种 action 使字形不贡献正常显示推进。

### 现场文本实验结果

| 检测项 | 当前 `.null` | 控制字形方案 |
|---|---|---|
| 第 9 行前缀 Y | 0，归属第 8 行 | 23，归属第 9 行 |
| 第 9 行换行符 Y | 21 | 23 |
| 第 9 行内容起点矩形 | `(359.47,0)` | **`(25,23)`** |
| 第 12 行前缀 Y | 66，归属第 11 行 | 94，归属第 12 行 |
| 第 12 行换行符 Y | 87 | 94 |
| 第 12 行内容起点矩形 | `(5,66)` | **`(25,94)`** |
| 第 10 行粗体前缀与正文 | 不同行 | 同一行 |
| `A\n- ` 的 EOF 光标 | 上一行末尾 | 当前列表缩进处 |

三种测试宽度均获得一致的行归属改善。

### 但是，控制字形仍需配合光标归一化

实验中的第 9 行插入点：

```text
索引 33 → X=25
索引 34 → X=25
索引 35 → X=25
```

第 12 行同样如此：

```text
索引 58 → X=25
索引 59 → X=25
索引 60 → X=25
```

这说明控制字形解决了目前观察到的跨行归属问题，但一个视觉位置仍然对应多个原始字符位置。

实际点击缩进区域时，布局层依然可能返回 `33`，而正确内容起点应是 `35`。

**所以我的最终建议是控制字形方案与光标归一化一起实施。**

本次实验只在当前 macOS 环境完成。项目最低支持 macOS 14，仍需在其他支持版本验证该方案，不能把当前实验视为 Apple 对所有系统版本的行为保证。

---

## 8.3 推荐的完整编辑器架构

```text
             原始 Markdown 字符串
                       │
                       ▼
              LiveMarkdownParser
                       │
              MarkdownDocument
               ┌───────┴─────────┐
               │                 │
               ▼                 ▼
        段落与行内语法        隐藏范围与合法插入点
               │                 │
               ▼                 ▼
        MarkdownStyler    MarkdownSelectionResolver
               │                 │
               ▼                 │
       TextKit 1 LayoutManager   │
       控制字形 + 零推进          │
               │                 │
               └───────┬─────────┘
                       ▼
             MarkdownLineGeometry
                       │
          ┌────────────┼────────────┐
          ▼            ▼            ▼
        装饰绘制      鼠标命中       光标导航
          │            │            │
          └────────────┼────────────┘
                       ▼
               原生 NSTextView
                       │
                 统一编辑事务
                       │
               SwiftUI / AppStore
```

整个方案继续使用：

- Swift 6
- AppKit
- NSTextView
- TextKit 1
- SwiftUI
- 单一原始 Markdown 字符串

不需要 WebView，不需要引入浏览器内核，不需要把 Markdown 替换成富文本附件字符串。

---

## 8.4 第一层：建立统一的逻辑行模型

建议扩展现有行信息，使其能够表达：

```swift
struct MarkdownLinePresentation {
    let lineRange: NSRange
    let fullLineRange: NSRange

    let contentStart: Int
    let contentEnd: Int

    let structuralPrefix: NSRange?
    let hiddenRanges: [NSRange]

    let firstVisibleCharacter: Int?
    let lastVisibleCharacter: Int?

    let newlineRange: NSRange?
    let isVirtualEOFLine: Bool
}
```

这是建议的职责示意，实际实现可以在 UI 层由现有解析结果生成，避免不必要地修改 Core 契约。

### 每种行的定位规则

| 行类型 | 推荐装饰锚点 | 推荐光标位置 |
|---|---|---|
| 普通列表 | 第一个可见内容所在视觉行 | 内容起点 |
| 空列表，有换行 | 本行换行符所属视觉行 | `contentStart` |
| 空列表，无换行 | 本行控制字形所在视觉行 | EOF |
| 空任务 | 同空列表 | 任务前缀之后 |
| 空引用 | 本行控制字形或换行符 | 引用标记之后 |
| 普通空行 | 本行换行符 | 行首 |
| 虚拟 EOF 行 | 有效 `extraLineFragmentRect` | EOF |
| 标题 | 本行内容或控制字形 | 根据显露状态决定 |
| 水平线 | 整个逻辑段落 | 点击后进入可编辑显露状态 |
| 围栏 | 围栏所在逻辑段落 | 点击后显露围栏 |

不能继续使用“未找到可见内容就返回行首隐藏字符”的通用回退逻辑。

---

## 8.5 第二层：建立统一的光标归一化器

推荐提供一个独立组件：

```swift
enum MarkdownSelectionIntent {
    case mouse
    case moveLeft
    case moveRight
    case moveUp
    case moveDown
    case lineStart
    case lineEnd
    case textInsertion
    case selectionExtension
    case programmatic
}
```

根据操作意图决定落点。

### 示例一：普通空列表

```text
原始字符       -   空格   \n
插入位置     0   1     2
```

实时模式下：

```text
允许输入的位置 → 2
```

当鼠标命中 `0` 或 `1`，统一映射到 `2`。

### 示例二：列表＋粗体

```markdown
- **内容**
```

```text
字符位置    0 1 2 3 4 5 6 7
原始内容    -   * * 内 容 * *
```

需要区别：

- 列表结构前缀 `0..<2`。
- 粗体起始标记 `2..<4`。
- 粗体内容 `4..<6`。
- 粗体闭合标记 `6..<8`。

点击可见内容时，先定位内容边界，再根据 Typora 式显露规则打开该 span。

列表结构前缀持续隐藏，行内 `**` 在激活时可以合法编辑。

### 示例三：隐藏链接

```markdown
[官网](https://example.com)
```

折叠状态下，普通左右移动不应逐个穿过隐藏 URL 字符。

进入链接编辑状态后，应允许访问全部原始语法。

### 必须遵守的规则

1. 禁止在实时折叠状态下向结构前缀内部直接输入。
2. 方向键处理要考虑移动方向，避免归一化后回到原位置。
3. 上下移动保留系统计算的期望横坐标。
4. 非空选区分别处理锚点和移动端。
5. 保留 macOS 的 selection affinity。
6. 不拆分 Emoji、组合字符及 UTF-16 代理对。
7. 源码模式关闭 Markdown 折叠位置限制。
8. 中文组合输入期间暂停主动归一化。

---

## 8.6 第三层：统一装饰、点击和光标几何

建议新增：

```swift
struct MarkdownLineGeometry {
    let firstFragmentRect: NSRect
    let lastFragmentRect: NSRect
    let paragraphRect: NSRect

    let contentOrigin: NSPoint

    let bulletRect: NSRect?
    let checkboxRect: NSRect?
    let quoteBarRect: NSRect?
}
```

让以下功能共享同一个结果：

```text
画圆点
画复选框
判断复选框点击
定位空行
计算代码块范围
校验插入点位置
```

避免每个功能分别推导行首位置。

### 是否需要重写 `drawInsertionPoint`？

建议作为最后的防御措施。

处理顺序为：

1. 修正隐藏字形。
2. 修正字符位置。
3. 修正段落和行几何。
4. 验证系统提供的插入点矩形。
5. 只有仍存在明确异常时才修正最终绘制矩形。

如果只修改 `drawInsertionPoint`，可能产生新的不一致：

- 表面光标正确，实际输入发生在其他位置。
- 中文输入法候选框仍跟随错误矩形。
- 自动滚动定位错误。
- 辅助功能读取的插入点错误。

鼠标操作应优先使用 [NSTextView.characterIndexForInsertion(at:)](https://developer.apple.com/documentation/appkit/nstextview/characterindexforinsertion%28at%3A%29)，然后结合逻辑行与操作意图归一化。

---

## 8.7 第四层：分离段落属性、内容属性和输入属性

当前 Styler 把这些处理混合在一次全文样式重建中。

建议拆为：

| 属性 | 范围 |
|---|---|
| `NSParagraphStyle` | `fullLineRange` |
| 行字体、正文颜色 | `lineRange`，必要时覆盖换行符的字体 |
| Markdown 隐藏属性 | 精确的 marker 范围 |
| 行内粗体、代码、链接 | `contentRange` |
| `typingAttributes` | 当前合法插入点独立计算 |
| 虚拟 EOF 样式 | typing attributes 与 extra line fragment |

空范围不应强行通过 `max(1, length)` 写入不存在的字符，应单独处理。

---

## 8.8 第五层：统一编辑事务与中文输入法保护

核心原则：

```text
一次用户编辑
    ↓
一次合法原文替换
    ↓
一次最终选区确定
    ↓
一次必要样式刷新
    ↓
一次绑定同步
    ↓
一个可撤销编辑动作
```

建议增加明确状态：

```swift
isApplyingEdit
isApplyingStyle
isApplyingExternalChange
hasPendingExternalUpdate
hasPendingModeChange
```

中文输入期间：

```text
hasMarkedText() == true
```

应暂停：

- 全文样式重建。
- 光标主动重定位。
- 跨笔记直接替换原文。
- 自定义格式化快捷键对组合文本的改写。
- 对原始字符范围的非必要结构化编辑。

组合完成后处理最终文本和待同步状态。

---

## 8.9 推荐文件拆分

现有 `NativeMarkdownEditor.swift` 已经达到 434 行，只剩 16 行空间，不能继续集中追加交互逻辑。

建议按以下职责拆分，目标行数均低于 450。

| 建议文件 | 职责 | 建议行数 |
|---|---|---:|
| `LiveMarkdownParser.swift` | 块级解析、逻辑行 | 220–300 |
| `MarkdownInlineParser.swift` | 行内标记、嵌套、转义 | 250–350 |
| `LiveMarkdownEditorOps.swift` | 新行、删除、缩进 | 200–300 |
| `MarkdownFormattingOps.swift` | 格式快捷键、选区映射 | 150–250 |
| `NativeMarkdownEditor.swift` | NSViewRepresentable 与组装 | 120–180 |
| `MarkdownEditorCoordinator.swift` | 文档同步、缓存、事务 | 200–300 |
| `LiveMarkdownNSTextView.swift` | 原生事件入口 | 220–320 |
| `MarkdownSelectionResolver.swift` | 插入点与选区规则 | 200–300 |
| `LiveMarkdownLayout.swift` | 字形生成、布局委托 | 120–200 |
| `MarkdownLineGeometry.swift` | 段落几何与命中测试 | 150–250 |
| `MarkdownDecorationRenderer.swift` | 圆点、复选框、卡片、胶囊 | 220–320 |
| `LiveMarkdownStyler.swift` | 样式应用与 typing attributes | 250–350 |

现有 `NativeMarkdownParser` 兼容模型也建议从 `NativeMarkdownEditor.swift:5–72` 单独迁出，避免两套解析器混在编辑器入口文件里。

这些是架构建议，涉及 Core 和 UI 部分应由项目规定的前端归属方实施。

---

# 九、建议补充的自动化测试

## 9.1 当前测试覆盖评价

`LiveMarkdownParserTests.swift` 当前只有 4 个 `@Test`：

| 测试 | 行号 | 已覆盖 |
|---|---|---|
| `parsesAllBlockKinds` | 7–47 | 基础块级语法 |
| `parsesInlineSpansAccurately` | 49–68 | 基础混排行内语法 |
| `editingHelpersWork` | 70–96 | 少量回车、退格和包裹 |
| `directPrefixInsertionOnlyAtLineStart` | 98–112 | 简单行首直通 |

现有测试最大的不足是：

**没有任何测试真正创建当前编辑器的 TextKit 布局并检查装饰、光标和点击位置。**

即使现在的全部逻辑测试通过，两个线上 Bug 仍然可以同时存在。

---

## 9.2 纯逻辑单测

建议使用 Swift Testing 参数化测试。

### A. 行解析与范围测试

| 编号 | 输入 | 预期 |
|---|---|---|
| A01 | 空字符串 | 存在可编辑的 EOF 逻辑行 |
| A02 | `"abc\n"` | 两个逻辑行，末行为零长度 |
| A03 | `"\n\n"` | 三个逻辑行 |
| A04 | `"abc\r\n"` | 正确处理两字符换行 |
| A05 | `"- \n"` | 空列表＋EOF 普通行 |
| A06 | `"- "` | 空列表，内容起点等于 EOF |
| A07 | `"- [ ] \n"` | 空任务，内容起点为 6 |
| A08 | `"> \n"` | 空引用保留合法插入点 |
| A09 | `"- **内容**"` | 结构起点和可见起点分别正确 |
| A10 | 现场第 8–13 行 | 严格断言六个源行范围和 EOF 行 |
| A11 | `"- 👩‍💻中文"` | UTF-16 范围正确，不拆分组合字符 |
| A12 | 连续空任务、列表、引用 | 每个逻辑行独立存在 |

### B. 行内语法测试

| 编号 | 场景 | 预期 |
|---|---|---|
| B01 | 粗体内部代码 | 正确识别内外层语义 |
| B02 | 粗体内部斜体 | 正确处理连续闭合星号 |
| B03 | `\*文字\*` | 不误识别为斜体 |
| B04 | `\- 内容` | 不识别为列表 |
| B05 | 带括号 URL | 完整保留 URL |
| B06 | 中文冒号、英文冒号混排 | 不破坏粗体范围 |
| B07 | 空代码块 | 开闭围栏归属相同 blockID |
| B08 | 未闭合代码块后换行 | EOF 仍处于代码上下文 |
| B09 | 四反引号包裹三反引号 | 按围栏长度正确闭合 |
| B10 | `- [x]` 无末尾空格 | 按确定的任务语法规则识别 |
| B11 | 行内代码包含 Markdown | 内部不再次解析 |
| B12 | 未闭合语法 | 保留原文，无非法范围 |

### C. 编辑操作测试

| 编号 | 操作 | 预期 |
|---|---|---|
| C01 | 列表行首回车 | 保留原结构 |
| C02 | 前缀内部回车 | 不拆断标记 |
| C03 | 列表行中回车 | 正确拆分两项 |
| C04 | 列表行尾回车 | 延续同级列表 |
| C05 | 空列表回车 | 正确退出 |
| C06 | 空任务回车 | 完整去除任务结构 |
| C07 | 多级 Tab 列表回车 | 保留原有缩进字符串 |
| C08 | 已完成任务回车 | 新任务默认未完成 |
| C09 | 引用回车 | 保留缩进与层级 |
| C10 | 粗体首字前退格 | 按结构策略正确执行 |
| C11 | 列表起点向前删除 | 不产生残缺前缀 |
| C12 | 多行 Tab | 全部目标行缩进 |
| C13 | 多行 Shift+Tab | 全部目标行反缩进 |
| C14 | 全选标题后取消标题 | 新选区合法 |
| C15 | 全选缩进列表后反缩进 | 新选区合法 |
| C16 | 已存在真实 URL 上按 `⌘K` | 不重复嵌套链接 |
| C17 | 空行按 `⌘B` | 不误进入水平线状态 |
| C18 | 跨行格式化 | 原文与选区符合确定规则 |
| C19 | 中文、Emoji 选区格式化 | 不破坏组合字符 |
| C20 | 任意合法编辑 | `NSMaxRange(selectedRange) <= 新文本长度` |

其中 C20 建议作为所有编辑操作共享的自动检查。

---

## 9.3 `@MainActor` TextKit 真实布局测试

这是本次修复最重要的新增测试层。

建议使用：

```swift
import AppKit
import Testing
import NotchPanelCore
@testable import NotchPanelUI

@MainActor
@Suite("实时 Markdown TextKit 布局")
struct LiveMarkdownLayoutTests {
    // 构造与生产环境一致的 NSTextStorage、
    // LayoutManager、TextContainer 和 NSTextView。
}
```

每个测试至少执行：

```swift
layoutManager.ensureLayout(for: textContainer)
```

之后再读取：

- `glyphIndexForCharacter(at:)`
- `lineFragmentRect(forGlyphAt:effectiveRange:)`
- `getLineFragmentInsertionPoints`
- 字符范围对应的矩形
- `characterIndexForInsertion(at:)`
- `selectedRange()`

### D. 几何与圆点回归测试

| 编号 | 测试场景 | 核心断言 |
|---|---|---|
| D01 | 现场 Bug 1 | 第 12 行圆点与第 12 行换行符属于同一视觉行 |
| D02 | 现场 Bug 2 | 第 9 行圆点不与第 8 行重叠 |
| D03 | 现场 Bug 1 光标 | 光标 X 大于圆点右边界 |
| D04 | 现场 Bug 2 光标 | 索引 35 的插入点属于第 9 行 |
| D05 | 空任务 | 复选框与任务内容起点属于同一行 |
| D06 | 空引用 | 竖条只覆盖引用自身的视觉行 |
| D07 | EOF 空列表 | 光标和圆点均位于上一段之后 |
| D08 | 连续三个空列表 | 三个圆点具有独立递增的 Y |
| D09 | 唯一内容为 `- ` | 首行缩进和光标正确 |
| D10 | `- **bold**` | 首个可见字符与光标位于同一行 |
| D11 | 水平线 | 不覆盖上一段 |
| D12 | 空围栏代码块 | 卡片上下边界正确 |
| D13 | 未闭合长代码块 | 卡片覆盖末行全部软换行 |
| D14 | 多级列表 | 每一级光标、图标及续行对齐 |
| D15 | 160 / 320 / 560 pt | 所有关键断言在不同宽度成立 |
| D16 | 源码模式切换 | 原始字符串不变，隐藏属性正确清除 |

核心回归断言可采用这样的形式：

```swift
#expect(
    abs(bulletRect.midY - expectedLineRect.midY) < 3
)

#expect(
    caretRect.minX > bulletRect.maxX
)

#expect(
    caretRect.midY > previousLineRect.maxY
)
```

实际容差应结合字体基线与段落间距调整。优先断言相对几何关系，避免写死特定 macOS 版本的字号和绝对坐标。

---

## 9.4 真实鼠标和键盘行为测试

### E. 命中与导航

| 编号 | 操作 | 验收结果 |
|---|---|---|
| E01 | 点击空列表圆点左侧 | 落在该项合法内容起点 |
| E02 | 点击圆点右侧 | 光标出现在圆点右侧 |
| E03 | 点击空列表行中部空白 | 仍定位到该行 |
| E04 | 点击普通空行 | 不进入相邻列表 |
| E05 | 点击标题起点 | 正确显露标题语法 |
| E06 | 点击粗体首尾 | 文字与光标位置一致 |
| E07 | 点击链接末字右半部分 | ⌘点击正确打开目标 |
| E08 | 点击链接后面的空白 | 不误触链接 |
| E09 | 连续左右方向键 | 不在隐藏前缀内部停留 |
| E10 | 连续上下方向键 | 不跳过空列表或错误返回上一行 |
| E11 | `⌘← / ⌘→` | 保留原生移动语义并避开折叠结构 |
| E12 | `⌥← / ⌥→` | 不在隐藏 URL 内无意义停靠 |
| E13 | 双击、三击 | 正确选词和选行 |
| E14 | 跨行拖动选择 | 显露范围及时更新，选区不异常跳动 |
| E15 | 全选复制粘贴 | 原始 Markdown 完整往返 |
| E16 | 编辑后 Undo / Redo | 原文、选区及样式一致 |
| E17 | 滚动后点击任务框 | 仅修改正确任务 |
| E18 | 点击其他位置的任务框 | 原编辑位置按规则保留 |

真实点击测试应在可连接 WindowServer 的 macOS 测试环境中完成。

建议通过测试用 NSTextView 子类记录最终 `drawInsertionPoint` 参数，并同时核对 `selectedRange()` 与输入后的原文，防止只验证光标外观。

---

## 9.5 中文输入法与笔记同步测试

| 编号 | 场景 | 验收结果 |
|---|---|---|
| F01 | 模拟 `setMarkedText` 后输入拼音 | 标记文本不被样式重建覆盖 |
| F02 | 组合期间按回车 | 优先确认候选 |
| F03 | 组合期间按退格 | 不误删列表前缀 |
| F04 | 组合期间切换源码 | 模式最终一致 |
| F05 | 组合期间切换笔记 | 不串写其他笔记 |
| F06 | 微信输入法行首输入 `- ` | 正确产生空列表 |
| F07 | 中文正文输入标点 | 不被行首规则截获 |
| F08 | 非 US 键盘输入符号 | 不强制映射为错误 ASCII |
| F09 | 笔记 A 编辑后切换 B 再 Undo | 不影响错误笔记 |
| F10 | 外部同步缩短正文 | 无越界选区 |
| F11 | AI 命名期间继续编辑 | 新正文完整保留 |
| F12 | AI 命名期间删除笔记 | 已删除笔记不被恢复 |
| F13 | 删除后撤销恢复 | 恢复唯一笔记 ID 和正确内容 |
| F14 | 连续快速修改标题与正文 | 两个字段均保留最新值 |
| F15 | 模拟保存失败 | 有明确可恢复提示 |

`setMarkedText` 可以覆盖输入法协议层行为，但不能代替微信输入法真实验收。第三方输入法仍需至少一次人工输入验证。

---

# 十、建议前端修复顺序

| 顺序 | 修复内容 | 验收标准 |
|---|---|---|
| 1 | 建立现场文本 TextKit 回归测试 | 当前实现能够稳定重现两处错位 |
| 2 | 替换 `.null` 行首隐藏机制 | 隐藏前缀和实际内容始终归属正确排版行 |
| 3 | 重构空行、EOF 与装饰几何 | 圆点、复选框、引用、围栏无跨行错位 |
| 4 | 增加光标归一化与输入前校验 | 点击后光标和实际输入位置一致 |
| 5 | 修复选区范围、智能命名和删除回写 | 不覆盖正文、不产生非法选区、不恢复已删除笔记 |
| 6 | 统一编辑事务与 IME 保护 | 中文组合输入稳定，Undo 行为完整 |
| 7 | 修复多行选区与快捷键 | 缩进、标题和格式切换支持完整选区 |
| 8 | 增量样式、布局和保存 | 普通光标移动不再触发全文重建 |
| 9 | 完善嵌套语法和复杂 Markdown | 复杂输入不误解析、不破坏原文 |

---

# 十一、最终审计结论

这两个线上 Bug 可以归纳为四个直接问题。

1. **`.null` 折叠使隐藏行首字形可能归属于上一视觉行。**
2. **`firstNonHiddenLocation` 在空语法行错误回退到隐藏字符。**
3. **TextKit 返回的零长度插入矩形可能落在上一行，即使原始字符索引正确。**
4. **编辑器缺少统一的合法插入点和选区映射机制。**

经过真实排版对照，我建议前端采用：

**`.controlCharacter + .zeroAdvancement`、完整段落样式、统一行几何、统一光标归一化、独立编辑事务。**

其中控制字形方案已经在本机实验中解决了现场文本两处关键的跨行几何错误，仍需补齐 NSTextView 真实点击、键盘导航、微信输入法及 macOS 14 兼容性验收。

修复过程中应保留原始 Markdown，不删除第 11 行真实空行，不插入零宽空格等占位字符，也不通过单独平移圆点或光标掩盖底层位置错误。

**本次仅完成只读工程审计与内存排版实验，没有修改任何项目文件，没有运行全仓测试。**