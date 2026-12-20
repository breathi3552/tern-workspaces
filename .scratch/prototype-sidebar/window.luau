-- PROTOTYPE — 随时可删。验证窗口侧栏的位置、事件和切换；仅用隔离窗口的真实会话作项目样本。
local mounted = false
local folded = {}
local mode = "append"
local function snapshot(cx)
    local projects, byId = {}, {}
    for _, session in cx.sessions:list() do
        local project = { id = session.id, name = session.name, current = session.current,
            folded = folded[session.id] == true, tabs = {} }
        table.insert(projects, project)
        byId[session.id] = project
    end
    local tabs = {}
    for _, tab in cx.session:tabs() do tabs[tab.id] = tab end
    for _, pane in cx.session:panes() do
        local tab = tabs[pane.tab]
        local project = tab and byId[tab.session]
        if project then
            table.insert(project.tabs, { id = pane.pane, title = pane.title ~= "" and pane.title or pane.kind or "Terminal",
                active = pane.pane == cx.session:focused() })
        end
    end
    return { projects = projects, mode = mode }
end

local function refresh(cx)
    if mounted then tern.ui.update("projects", snapshot(cx)) end
end

local function hide()
    mounted = false
    tern.ui.unmount("projects")
end

local function dispatch(ev, cx)
    if ev.key == "hide" then hide(); return end
    if ev.key == "append" or ev.key == "share" or ev.key == "replace" then
        mode = ev.key
        refresh(cx)
        return
    end
    local verb, id = ev.key:match("^(%a+)%-(%d+)$")
    id = tonumber(id)
    if ev.ev == "menu" then verb = ev.value end
    if verb == "fold" then
        folded[id] = not folded[id]
    elseif verb == "project" then
        cx.sessions:switch(id)
    elseif verb == "new" then
        cx.sessions:switch(id)
        cx.layout:new_tab({})
    elseif verb == "pane" then
        local pane = cx.session:pane(id)
        if not pane then return end
        for _, tab in cx.session:tabs() do
            if tab.id == pane.tab then
                cx.sessions:switch(tab.session)
                cx.layout:focus(id)
                break
            end
        end
    end
    refresh(cx)
end

local function show(cx)
    if mounted then refresh(cx); return end
    tern.ui.mount("projects", {
        ui = "projects", slot = "sidebar.panel", model = snapshot(cx), event = dispatch,
        closed = function(reason, err, nx)
            mounted = false
            if reason == "failed" then nx:toast("error", "Projects probe", err) end
        end,
    })
    mounted = true
end

local function toggle(cx)
    -- Only an explicit user request may change the host's tab layout.
    local horizontal = cx.settings:get("tabs") == "Horizontal"
    local hidden = cx.settings:get("tabs_autohide")
    if horizontal then cx:action("toggle_tab_orientation") end
    if hidden then cx:action("toggle_sidebar") end
    if mounted and not horizontal and not hidden then hide() else show(cx) end
end
tern.command({ id = "toggle", title = "Toggle Projects Probe", keys = { "ctrl+alt+b" }, run = toggle })
tern.files.button({ id = "projects", icon = "folder", title = "Toggle Projects Probe", run = function(_, cx) toggle(cx) end })
tern.on("window_start", show)
tern.timer(100, show)
for _, event in { "focus", "tab_created", "tab_closed", "pane_created", "pane_closed", "session_ended", "title" } do
    tern.on(event, function(_, cx) refresh(cx) end)
end
