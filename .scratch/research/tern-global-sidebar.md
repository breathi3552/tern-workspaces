# Projects 接入 Tern 全局侧栏的可行性

## 结论与依据范围

桌面 Tern `0.9.58 (c20453c)` 的 `sidebar.panel` 已实测可挂载跨标签页的项目树，不创建 pane。**默认只是追加；独占可以实现，但依赖宿主 CSS，不是官方提供的替换接口。** 按 [ADR-0001](../../docs/adr/0001-window-projects.md)，正式迁移时重写展示层并移除 Projects Widget 和悬浮卡片。终端、Agent 和其他工作区块仍在工作区运行。

2026-12-16 查询 [GitHub 分支](https://github.com/breathi3552/tern-workspaces/branches/all)、[PR](https://github.com/breathi3552/tern-workspaces/pulls?q=is%3Apr)、远端 refs 及 GitHub GraphQL：仅见 `main`（[2bc4440](https://github.com/breathi3552/tern-workspaces/commit/2bc44405448c40a6b19bd2c98963aee3b61e3490)），没有 PR。未取得所述调研分支。源码行号指本地工作区，含尚未提交的开关、重启恢复等改动。

## Windows 原型实测

在仓库根目录执行 `pwsh -NoProfile -File .scratch/prototype-sidebar/start.ps1`。启动器使用独立的临时配置和守护进程，关闭窗口会停止该沙盒中的程序。仅用于试验，勿在其中运行长期任务。通过项目树顶部按钮切换下列模式；收起后从命令面板执行 `Toggle Projects Probe` 或点 Files 标题栏的文件夹按钮恢复。

![追加、分区、独占：同一个 Tern 窗口的侧栏截图](sidebar-modes.png)

在 1100 × 720 CSS 像素的窗口内，`tern ctl tree '#sidebar > *'` 返回以下可见布局：

| 模式 | Projects 挂载区域 | 原生列表及搜索框 |
|---|---|---|
| 追加 | 220 × 232，位于搜索框下方 | 保留 |
| 分区 | 220 × 296，侧栏下部约 45% | 保留 |
| 独占 | 220 × 658，填满侧栏可用高度 | 隐藏；收起 Projects 后立即恢复 |

- [宿主样式](../prototype-sidebar/projects.css) 通过 `#sidebar:has(.probe.replace)` 限定生效条件，只在独占模式隐藏 `.tn-vt` 和 `.tn-vt-find`。这是视觉替换，原生标签和会话仍存在。宿主改名可能让原生列表重新出现；正式版本应保留恢复原生导航的方法，避免永远隐藏未绑定的会话。
- [窗口入口](../prototype-sidebar/window.luau) 和 [交互视图](../prototype-sidebar/projects.luau) 使用隔离窗口的真实 Tern 会话作为样本，不读取用户的项目或对话。实测两个会话间点击切换、跨会话聚焦窗格、折叠展开、右键新建标签页、Files 按钮和命令面板重新打开都成功。新建后 `state` 报告四个标签各一个窗格，无 Projects 分屏、无 Widget。
- 顶部标签模式下 `tree .probe` 可见数为零；自动隐藏时面板移到窗口外。显式打开命令读取 `tabs` 和 `tabs_autohide` 后可通过原生动作恢复可见，但会改变窗口布局偏好。建议只在用户明确选择侧栏模式时切换，避免启动时强行修改偏好。
- 命令面板显示 `Ctrl+Alt+B`；`tern ctl key` 模拟未能触发，未验证物理键盘。测试没有覆盖 OMP 历史、Agent 状态、项目重绑、长列表滚动、Android 或其他 Tern 版本。

## 一手接口证据

来源为该版本 `tern docs <页面>` 及 `tern plugin types DIR` 导出的 `tern.d.luau`。

- `reference/manifest:159–222`、`guides/blocks:216–247`：清单用 `[ui.projects]` 声明 `entry` 和可选 `styles`。在 `window.luau` 调用 `tern.ui.mount("projects", {ui="projects", slot="sidebar.panel", model=..., event=..., closed=...})`。不能在清单条目写 `slot="sidebar.panel"`，它不是 pane 插槽。
- `tern.d.luau:3070–3096`：`event(ev, cx: WindowCx)` 让项目操作继续使用窗口 API；`update(id, model)` 保留节点，未知 ID 会报错；同 ID 再次 mount 会替换实例。`unmount(id)` 不触发 `closed`；`closed(reason, error, cx)` 的原因是 `dismissed`、`detached`、`failed`。重载会移除挂载。
- `guides/blocks:66–100,130–194`：UI 入口使用带稳定键的节点、`ui.bind`、`ui.send`、`ui.menu`、`ui.confirm` 或 `tern.kit.view()`。支持点击、右键/长按、键盘和滚动。UI 包不能调用窗口 API 或执行程序。现有 Canvas 的 `Node`、`.sf-*` 样式与 `canvas_action` 不能直接作为新挂载的渲染和输入协议。
- `concepts/architecture:10–31,51–59`：窗口插件实例按窗口运行，Web 标签页不运行窗口入口。不能把「全局」理解为跨所有设备共享同一 UI。`guides/blocks:220–247` 对终端和网页的嵌入授权描述不一致；现有面板只发起打开和聚焦，不依赖嵌入，故这不是迁移前提。

## 逐项对照

以下为按接口推导的迁移判断，不是实机通过记录。

| 功能 | 判断及处理 | 当前证据 |
|---|---|---|
| 项目增删改、展开折叠、切换、关闭原生会话、重启重绑 | 保留注册表、会话和目录匹配；新 UI 只发项目 ID 与操作。移除项目和关闭会话仍为不同动作。 | `window.luau:89–174,242–326,1139–1183,1611–1679` |
| 实时 Tab/Block 树、聚焦、关闭、Agent 等待/运行/耗时/失败/完成未读 | 复用快照与窗口事件，重写行、选中态及菜单。隐藏时仍更新窗口标题；扫描完成和计时器都要改为更新已挂载面板。 | `window.luau:464–600,635–868,1112–1118,1680–1706,1959–2041`；`reference/api-window:817–846` |
| 新建 Agent、终端及 9 种原生 Block，根目录锁定 | 保留窗口命令；不再以 Projects pane 作为启动目标。没有合适内容 pane 时新建标签。用户主动创建的 Canvas 仍是普通内容。 | `window.luau:351–412,744–757,1185–1218,2075–2129` |
| OMP 历史、去重、分页、置顶、重命名、删除确认、恢复 | 复用窗口层 Node.js 扫描和管理脚本、选择器、输入框。把展示字段和 ID 交给 UI；禁止从 UI 直接接收待执行的命令或待删除的路径。 | `window.luau:602–625,871–943,1074–1124,1339–1361,1707–1787`；`reference/api-window:974–982` |
| 添加目录、手输路径、快捷键、Files 三个按钮、窗口标题 | 保留原生入口；不迁移底部 Widget 或悬浮卡片。Windows 目录对话框仍依赖 `pwsh`，窗口侧扫描不会因迁移自动变成远程扫描。 | `window.luau:1220–1337,1801–1951,2131–2182`；`reference/api-window:500–513,719–743`；`reference/api-shared:464–477` |

## 会改变的行为与验收建议

1. **显隐分两层。** 插件挂载与整个 Tern 侧栏的可见性分别管理。`guide/tabs-panes-sessions:34–41`、`reference/actions:284` 说明原生侧栏有独立显隐、自动收起和 `toggle_sidebar`；`UiMount` 没有宽度、激活或查询可见性的字段。保存用户的 Projects 开关意图，不沿用旧分屏宽度。
2. **每个窗口一份。** 替换 `window.luau:969–1072,1789–1798,2043–2067` 的逐 Tab Canvas 创建、锁、比例和关闭判断；保留普通 pane 关闭的状态与历史更新。升级时仅处理能确认归属的旧 Projects，避免误关普通 Canvas 或其他插件。切换 Tab、Session、重载、关闭最后一个内容 pane 及快速连续点击后，都不应多出 Projects 分屏。旧测试 `tests/sidebar.luau:25–51` 中每个 Tab 对应不同 pane 的断言不再适用。
3. **正式迁移前**，验证未绑定会话导航、长列表滚动位置、手动关闭后重启不重开，以及隐藏时状态继续更新。`README.md:3` 的 `0.9.35+` 是旧插件声明，不能推定该版本支持新清单或挂载。Android 仍须真机核验（`todo.md:3`）。
