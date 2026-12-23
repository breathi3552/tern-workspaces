# 测试取舍

依据：[行为规范](../SPEC.md)。基线为原 11 个测试文件的最近一次完整串行运行（Windows，45/45、零跳过、434.40 秒）。下表按迁移前每个文件内的声明顺序编号；`CLI` 指原 `tests/history.test.mjs`，其他均为 `tests/e2e/`。每项只有一个裁决。CONVERT 只表示保留表中列出的契约，未保留的变体见 [专项验收](../SPEC.md#走读示例与专项验收)，不能按原覆盖范围计数。

| 原用例 | 裁决 | 规则、去向与取舍 |
| --- | --- | --- |
| bindings 1 同名与旧 ID | FOLD | BIND-1 · 同名冲突提示走读，错误认领由 4 防守。 |
| bindings 2 重载与冷恢复 | KEEP | BIND-2 / WORK-2 · 真正重启 daemon，验证原窗格及新分屏根。 |
| bindings 3 第二窗格 cd | FOLD | BIND-1 · 不以 cwd 认领的变体，保留首窗格同 ID 反例。 |
| bindings 4 同 ID 不同根 | KEEP | BIND-1 · 重启后构造相同 ID，切目录后仍不能认领。 |
| bindings 5 手输后 cd | FOLD | BIND-1 · 手输登记见 projects.txt；同名冲突列入专项。 |
| bindings 6 同名竞争 | FOLD | BIND-2 · 竞争者选择列入改名专项。 |
| bindings 7 分阶段恢复 | FOLD | BIND-2 · 冷恢复保留，改名时机转专项。 |
| bindings 8 过期关闭 | FOLD | BIND-2 · 目标消失时的菜单竞态转专项。 |
| bindings 9 原生改名后重启 | FOLD | BIND-2 · 原生改名后立即重启转专项。 |
| projects 1 名称 | CONVERT | PRJ-1 · projects.txt 手输两根，修剪名称、拒绝大小写冲突后仍可操作原项目。 |
| projects 2 Files 与移除 | CONVERT | PRJ-1/2 · spaces.txt 移除后原 shell 仍可用；Files 根另验。 |
| projects 3 登记失败 | KEEP | PRJ-1 · 只读、损坏、重试和重开涉及真实磁盘。 |
| projects 4 取消与近期目录 | CONVERT | PRJ-1/2 · projects.txt 取消后仍为空，再手输成功；近期目录走读。 |
| projects 5 Windows 选择器 | FOLD | PRJ-2 · 特殊字符与原生对话框列入 Windows 专项。 |
| navigation 1 宿主导航 | CONVERT | NAV-1 · projects.txt 隐藏再显示，visibility 检查原窗格不变。 |
| visibility 1 过滤和滚动 | CONVERT | NAV-3 · projects.txt 验证路径、无匹配、重开和清除；像素坐标不作门禁。 |
| visibility 2 顶部布局 | CONVERT | NAV-2 · spaces.txt 从顶部标签主动显示；启动布局另验。 |
| visibility 3 自动隐藏 | FOLD | NAV-2 · Files 切换由双窗口覆盖，自动隐藏另验。 |
| visibility 4 快捷键 | CONVERT | NAV-4 · 两个原生场景操作 B/A/H/P，H 覆盖未绑定回退。 |
| visibility 5 双窗口 | KEEP | NAV-1 · 跨窗显隐和重载不能用单窗代替。 |
| disable 1 停用 | FOLD | NAV-1 · 宿主设置的停用与重启用列入专项。 |
| launch 1 过期菜单 | FOLD | BIND-2 · 与过期关闭一起做专项验收。 |
| launch 2 新建与分屏 | CONVERT | WORK-1/2 · spaces.txt 校验新终端目录，冷恢复验证原生分屏；空空间另验。 |
| launch 3 两入口 | CONVERT | WORK-1 · spaces.txt 选实际 Terminal，不逐项比对菜单。 |
| launch 4 Git 与文件 | FOLD | WORK-1 · 第二仓库与文件落点需专项验证。 |
| launch 5 两种 Agent | FOLD | WORK-1/2 · 真实进程保留在 agents/history；两种入口的 cwd 另验。 |
| blocks 1 聚焦与后台关闭 | CONVERT | NAV-3 · spaces.txt 从另一个空间返回并聚焦原终端；同名及后台关闭另验。 |
| blocks 2 过期关闭 | FOLD | NAV-3 · 目标消失时不误关同名项列入专项。 |
| blocks 3 刷新锚点 | FOLD | NAV-3 · 主动刷新坐标另验，计时重绘仍在 agents。 |
| agents 1 并发回合 | KEEP | WORK-3 · 双进程的完成、失败、未读与隐藏期间事件。 |
| history 1 恢复同名项 | CONVERT | OMP-1 · 并入 history 2 的同名恢复、关闭释放与原窗格保护。 |
| history 2 实时切换 | KEEP | OMP-1 · 真实 OMP 切换同名对话，验证头部身份而非文件名。 |
| history 3 Files 历史 | FOLD | PRJ-2 / OMP-1 · Files 指向非当前项目列入专项。 |
| history 4 扫描失败 | CONVERT | OMP-1 · transcripts.txt 保留局部损坏时的有效记录；全失败刷新另验。 |
| history 5 首份转录 | FOLD | OMP-1 · 首次写入前的身份窗口列入专项。 |
| manage 1 旧置顶 | CONVERT | OMP-2 · transcripts.txt 跨扫描窗口，manage 保留置顶优先和重开；分页另验。 |
| manage 2 改名 | CONVERT | OMP-2 · transcripts.txt 检查重扫、同名和原文字节；展示一致性另验。 |
| manage 3 删除 | CONVERT | OMP-3 · 同一对同名转录覆盖取消、过期、两种权限故障和删除。 |
| manage 4 操作中切换 | KEEP | OMP-1/2/3 · 第二客户端切换使待执行操作失效。 |
| manage 5 异主机 | FOLD | OMP-1 · 修改本地登记不等于双主机；保留异主机隔离专项。 |
| manage 6 取消置顶失败 | CONVERT | OMP-3 · 合入 manage 3，验证只读登记时转录与置顶仍在。 |
| CLI 1 旧置顶 | CONVERT | OMP-2 · transcripts.txt，文件名不同的旧置顶仍能找到。 |
| CLI 2 过期改名 | CONVERT | OMP-2 · transcripts.txt，过期拒绝及长消息后重新扫描。 |
| CLI 3 损坏记录 | CONVERT | OMP-1 · transcripts.txt，混合坏元数据和可用对话。 |
| CLI 4 过期删除 | CONVERT | OMP-3 · transcripts.txt，同长度修改、缺失及重新选择后删除。 |

## 执行证据

- 原 45 项：KEEP 7、CONVERT 20、FOLD 18、FIX 0、DELETE 0。转换是多对一，不按脚本步骤或主题重复计数。测试及驱动代码从 2,373 行降到 1,186 行，无生产代码变更。
- Windows、Tern 1.0.2、Node.js 24.18：`npm test` 的 3 个原生场景各跑浅色与深色，6 次全部通过，45.88 秒；`npm run e2e` 桌面 8/8，零跳过，122.41 秒。两层合计 168.29 秒。基线是历史运行，不是同版本同负载的基准测试。未确认需标记预期失败的产品缺陷。
- 原生隔离依据：[Tern 1.0.2 发布说明](https://github.com/stencil-hq/tern/releases/tag/v1.0.2)、[scratch_dir](https://github.com/stencil-hq/tern/blob/v1.0.2/app/tern/src/session.rs)。Windows 的临时目录可能跨场景复用，`npm test` 每次分配独立目录，项目场景结束时还原空列表。`wait` 推进的是 Tern 虚拟时钟，结果依赖行、选择器和终端输出。
- 隔离副本中逐项变异并还原。原生场景分别放行重名、改用 shell 目录；转录脚本独立破坏旧置顶、过期改名、坏 ID、实际删除。桌面逐项破坏新分屏根、同 ID 目录校验、登记落盘确认、窗口隔离、未读标记、实时身份、过期删除和实时切换保护，另破坏删除前置顶写入确认。15 项均在目标行为处失败；不计后续主题受残留登记影响的连带失败。
