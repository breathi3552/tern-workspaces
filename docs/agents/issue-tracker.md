# Issue tracker: GitHub

工单和规格使用 `breathi3552/tern-workspaces` 的 GitHub Issues。在仓库中使用 `gh`，从 origin 推断仓库。

- 发布：`gh issue create --title "标题" --body-file -`，正文通过标准输入传入。
- 读取：`gh issue view N --json number,title,body,labels,comments`。
- 筛选：`gh issue list --state open --label "标签"`，不限定标签时省略 `--label`。
- 评论：`gh issue comment N --body-file -`。
- 调整标签：`gh issue edit N --add-label "新标签" --remove-label "旧标签"`，按需使用各参数。
- 关闭：`gh issue close N --comment "原因"`。

**PRs as a request surface: no.** PR 不作为分诊入口。编号不明确时先用 `gh pr view N` 区分 PR 与 Issue。

## Wayfinder

地图使用 `wayfinder:map` 工单，子工单标记 `wayfinder:research`、`wayfinder:prototype`、`wayfinder:grilling` 或 `wayfinder:task`。优先用 GitHub 子工单及依赖关系；不支持时用地图任务列表、子工单首行 `Part of #N` 和 `Blocked by: #N`。

按地图顺序认领首个未关闭、无负责人且阻塞项均已关闭的子工单：`gh issue edit N --add-assignee @me`。完成后评论结论、关闭子工单，再把摘要和链接补回地图。
