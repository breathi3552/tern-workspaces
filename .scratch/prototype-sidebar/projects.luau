-- PROTOTYPE — 随时可删。侧栏是窗口挂载点，不是一个工作区块。
local function button(ui, key, parent, class, label)
    ui.el(key, parent, "button")
    ui.classes(key, class)
    ui.text(key, label)
    ui.bind(key, "click")
end

local function rows(ui, model)
    ui.classes("panel", "probe " .. model.mode)
    for _, key in { "append", "share", "replace" } do
        ui.classes(key, model.mode == key and "choice chosen" or "choice")
    end
    ui.el("rows", "panel", "div")
    ui.classes("rows", "rows")
    for _, project in model.projects do
        local row = "row-" .. project.id
        local key = "project-" .. project.id
        ui.el(row, "rows", "div")
        ui.classes(row, project.current and "project current" or "project")
        button(ui, key, row, "name", project.name)
        ui.bind(key, "contextmenu")
        button(ui, "fold-" .. project.id, row, "fold", project.folded and "展开" or "折叠")
        if not project.folded then
            for _, pane in project.tabs do
                button(ui, "pane-" .. pane.id, "rows", pane.active and "leaf active" or "leaf", pane.title)
            end
        end
    end
end

return {
    mount = function(ui, model)
        ui.el("panel", "", "div")
        ui.el("header", "panel", "div")
        ui.classes("header", "head")
        ui.el("title", "header", "span")
        ui.text("title", "Projects")
        button(ui, "hide", "header", "hide", "收起")
        ui.el("modes", "panel", "div")
        ui.classes("modes", "modes")
        button(ui, "append", "modes", "choice", "追加")
        button(ui, "share", "modes", "choice", "分区")
        button(ui, "replace", "modes", "choice", "独占")
        rows(ui, model)
    end,
    update = function(ui, model)
        ui.remove("rows")
        rows(ui, model)
    end,
    event = function(ui, ev)
        if ev.ev == "contextmenu" then
            ui.menu(ev.key, { { id = "project", label = "切换会话" }, { id = "new", label = "新建标签页" } },
                { x = ev.clientX, y = ev.clientY })
        elseif ev.ev == "click" or (ev.ev == "menu" and ev.value ~= "") then
            ui.send(ev.key, ev.ev, ev.value or "")
        end
    end,
}
