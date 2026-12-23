# Tern Project Space 行为规范

范围：Projects 全局侧栏、项目注册与 Tern Session 绑定、工作区块及 OMP 历史。独立意图来源为 [README](README.md)；[术语表](GLOSSARY.md) 补充身份和状态的定义。[测试账本](tests/AUDIT.md) 记录自动化覆盖和取舍，不是新增产品需求的来源。

`read` 表示以文档和意图走读检验；`test` 表示涉及宿主、磁盘、外部进程、不可逆操作或难以靠走读判断的时序，适合在可观察的边界验证。层级不代表现有测试已证明该规则的全部分支。本规范没有仅靠类型或模式即可保证的规则。

| 规则 | 意图与可观察规则 | 层级与依据 | 示例 |
| --- | --- | --- | --- |
| INST-1 安装入口 | 安装使用公开插件 ID；本地链接就地加载，两者为替代入口。 | `read` · [安装](README.md#installation) | 安装 `github.com/breathi3552/tern-workspaces`，或从含 `plugin.toml` 的 checkout 运行 `tern plugin link .`。 |
| INST-2 初装边界 | 停用旧插件后安装，新插件从空项目列表开始，不导入旧绑定、置顶或侧栏偏好，不删除项目文件、Tern Sessions 或 OMP 转录。 | `test` · 磁盘与迁移；[安装](README.md#installation) | 旧插件有 Atlas；初装后需重新登记 Atlas，原工作和对话仍存在。 |
| INST-3 环境前提 | OMP 历史依赖桌面 Node.js，恢复要求 PATH 上有 `omp`；Windows 文件夹选择器要求 `pwsh`。 | `read` · [安装](README.md#installation) | 配好桌面上的 Node.js 和 `omp` 后再使用对话恢复。 |
| PRJ-1 登记与移除 | 通过 Add Project 选择项目根；名称忽略首尾空白与大小写后须唯一。移除登记与绑定，不关闭工作或删除文件。 | `test` · 磁盘持久化及数据保护；[入门](README.md#getting-started) | 已有 `Atlas` 时不能以 ` atlas ` 作另一个项目名；改名后可登记另一目录。移除 Atlas 后原窗格仍在。 |
| PRJ-2 目录来源 | Windows 文件夹选择器总浏览桌面主机；添加远端目录须连接该主机并手输路径。Files 标题栏的添加项目、打开 OMP 历史使用 Files 根。 | `test` · 操作系统和宿主目录边界；[安装](README.md#installation)、[显隐](README.md#showing-and-hiding-projects) | 当前项目为 Atlas，但 Files 指向 Other；从 Files 发起的操作使用 Other。 |
| BIND-1 绑定与当前项目 | 一个项目只绑定其主机上的一个 Tern Session；只有活动 Tern Session 的已绑定项目才是当前项目。同名、展开项目或 shell 恰好进入项目根均不能建立绑定；`cd` 不改变项目根。 | `test` · 宿主身份与时序；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#项目与绑定) | 未绑定终端进入 Atlas 根，仍没有当前项目；另一 Tern Session 名为 Atlas 也不能被认领。 |
| BIND-2 关闭与恢复 | Tern 重启后若恢复了绑定的 Tern Session，Projects 重连它。关闭 Tern Session 不移除项目；再打开项目空间时按需创建。名字被占用时可改项目或冲突的 Tern Session 名。 | `test` · 宿主生命周期、持久化；[入门](README.md#getting-started) | 关闭 Atlas 的 Tern Session 后仍能看到 Atlas；主动打开时需要才创建新的 Tern Session。 |
| NAV-1 侧栏与原生导航 | 初装时，Projects 在可见侧标签栏替代原生列表与过滤，不占窗格。隐藏 Projects 恢复原生列表与过滤（含未绑定工作），不关闭工作；每窗独立记忆显隐，跨标签、项目空间切换、插件重载和重启。 | `test` · 宿主导航与窗口持久化；[显隐](README.md#showing-and-hiding-projects)、[术语表](GLOSSARY.md#导航) | A 隐藏、B 显示；切换或重开 A 后可从原生列表找回原来的未绑定窗格。 |
| NAV-2 原生布局 | 启动、刷新不改变顶部标签与自动隐藏。侧栏不在屏幕上时，主动切换按需启用侧标签并关闭自动隐藏；再次隐藏 Projects 后恢复原生侧标签列表。 | `test` · 宿主布局边界；[显隐](README.md#showing-and-hiding-projects) | 顶部标签在启动后仍在顶部；用户运行 Toggle Projects View 才切到侧栏。 |
| NAV-3 树与过滤 | 展开项目可见区块、标签、Agent 状态和本地 OMP 历史。可按名或路径过滤；Esc 或 Clear filter 返回先前位置；每窗隐藏与重新显示后保留自己的过滤和滚动位置。 | `test` · 宿主视口和输入；[入门](README.md#getting-started) | 搜索 Atlas 的目录片段，隐藏再打开 Projects 仍可见该过滤结果；清除后回到此前位置。 |
| NAV-4 可用入口与快捷键 | 命令面板、Files 抽屉标题和快捷键可切换 Projects。公开快捷键前缀为 Ctrl+Alt（macOS 为 Cmd+Alt）：B 切换，A 添加项目，H 打开当前项目 OMP 历史（无当前项目则添加），P 切换项目空间。 | `test` · 宿主键盘路由及公开快捷键；[显隐](README.md#showing-and-hiding-projects)、[快捷键](README.md#shortcuts) | Windows 下按 Ctrl+Alt+P 应打开 Switch Project Space；无当前项目时按 Ctrl+Alt+H 进入添加项目。 |
| WORK-1 区块菜单 | `+` 与项目右键均可启动 Agent、Terminal、Browser、Note、Database、Notebook、Board、Canvas、Task Manager、Screen 或 Git。Git、Notebook、Board 使用项目根而非 shell 当前目录。 | `test` · 宿主进程、Git 与文件系统；[入门](README.md#getting-started) | Atlas 的 shell 已 `cd` 到 Beacon，从 Atlas 菜单启动 Git 仍打开 Atlas 的仓库。 |
| WORK-2 原生新建命令 | 在项目空间，`new_tab`、`new_shell_block`、`new_agent_block`、`split_right`、`split_down` 的新窗格从项目根启动。 | `test` · 宿主命令与进程边界；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#项目与绑定) | 原 shell 在 Atlas 子目录，新分屏从 Atlas 根启动，原 shell 不因该操作改目录。 |
| WORK-3 Agent 状态 | 树展示的是 Agent 的交互状态；回合完成不等于进程退出，未读表示用户尚未查看该结果。 | `test` · 外部事件与并发；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#工作内容与对话) | 同一项目两个 Agent 可分别完成和失败；完成的 Agent 进程仍可继续交互。 |
| OMP-1 作用域与恢复 | 历史关联项目根，显示本地可恢复且当前未打开的对话。选择未打开对话在新窗格恢复，而不是重开整个 Tern Session；标题不是身份。 | `test` · 外部进程、文件与实时身份；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#工作内容与对话) | 两条标题都叫 Design；打开第一条只隐藏这一条的恢复选项，第二条仍可选择。 |
| OMP-2 置顶、改名与版本 | 可置顶和改名；置顶改变排序优先级而不改变对话身份。记录在扫描后变化时，刷新并重新选择再操作。 | `test` · 文件持久化与过期选择；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#工作内容与对话) | 置顶旧对话可让其优先展示；外部修改发生后不能用旧选择给记录改名。 |
| OMP-3 永久删除 | Delete conversation… 必须确认；Delete permanently 从磁盘移除所选本地转录，不以同名作为删除目标。 | `test` · 不可逆文件删除；[入门](README.md#getting-started)、[术语表](GLOSSARY.md#工作内容与对话) | 取消确认应保留文件；确认删除 Design A 不删除同名 Design B。 |

## 测试边界

`tern plugin test` 驱动真实项目树、选择器、快捷键、Tern Session 与 shell；转录场景由 shell 调用文件检查脚本，不另设单元测试入口。桌面 E2E 只验证跨窗口、冷启动、真实 Agent/OMP 和磁盘故障。每条规则可有多组示例，自动化以代表性结果为准，不穷举每个入口和布局。

### 走读示例与专项验收

以下变体不再逐个启动桌面窗口。改到对应集成时，按表检查；不能把相邻的自动化结果当作这些变体已通过。

| 规则 | 输入 | 预期结果 |
| --- | --- | --- |
| PRJ-1/2 | 手输空路径、空白新名；从近期目录选择 Recent；Windows 选择 `O'Brien` | 空输入不产生登记或改名；近期目录显示自己的历史；重选同一目录保留自定名称。 |
| PRJ-2 / OMP-1 | Files 固定在 Other，当前项目 Atlas | 添加与历史只针对 Other；未登记时不能回退到 Atlas。 |
| BIND-1/2 | 目标改名为 Atlas-2，竞争者名为 Atlas；关闭目标后操作旧菜单 | 不按同名认领；仍能返回原目标；过期操作不重建，只有主动打开才重建。 |
| NAV-1/2 | 顶部标签、自动隐藏、停用插件、未绑定工作 | 启动不主动改布局；按需显示项目树，停用后原生导航仍可用。 |
| NAV-3 | 长列表滚动后过滤、刷新再清除；同名终端之一已经关闭 | 恢复原位置和焦点，过期关闭操作不应转向另一个区块。 |
| WORK-1/2 | Atlas 终端切到 Beacon 后，右键打开 Git、Notebook、Board，或执行原生新建 | 从 Atlas 根打开；未绑定时不接管原生目录。 |
| OMP-1 | 首份转录尚未写出、扫描全失败、同路径但不同主机 | 已打开对话不重复恢复；失败后可重试；异主机不得读写另一台机器的历史。 |
| OMP-2/3 | 置顶较旧项、取消置顶、改名后重开 | 树和选择器反映置顶顺序和新名称；同名项不互相影响。 |

## 非目标

- 不从旧插件导入设置，也不把 shell 的 `cd` 或相同名称当作项目绑定。
- 不用 Projects 取代 Tern 的所有原生布局与导航；不把侧栏显隐作为结束工作或解除绑定的操作。
- 不把 OMP 对话与 Tern Session 视为同一种对象；本地 OMP 历史不等同于远程主机的历史服务。
- 不固定扫描窗口和页面大小、转录元数据格式、内部事件顺序、Board 自动生成文件名或私有 UI 状态。

## 未决与审计边界

- README 未细述注册或置顶写入失败的恢复步骤、坏记录/扫描全失败的降级策略、挂起动作失效的细粒度行为。账本在磁盘与工作保护边界保留相关用例，不把具体告警文案、事务实现或缓存政策升级为规范。
- 刷新精确保留坐标与键盘焦点、后台关闭区块、未绑定原生命令的 cwd、停用后重新启用的行为未逐项规定；账本将其作为宿主兼容性或工作保护证据，不视为新的公开承诺。
- 冷恢复时构造相同 ID 不证明宿主真实复用 ID。当前桌面验证环境为 Windows Tern 1.0.2；不推断 macOS 快捷键、跨平台、真实双主机或旧版升级结果。
