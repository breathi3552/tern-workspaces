--!strict
-- Project Spaces (Unified Single-View Tree + Native Widget/Files Integration):
-- One clean tree view showing all persistent projects, live session tabs, and omp history
-- with right-click native menus, zero-clutter UI, status-bar widget, Files button,
-- and strict root-locked shortcuts.

local ui = tern.ui

local REGISTRY_KEY = "registry:v1"
local SIDEBAR_KEY = "sidebar:v1"
local OWNER = "tern-workspaces"
local WIDGET_ID = "project"
local MAX_HISTORY_TREE = 8
local MAX_HISTORY_PICK = 24
local MAX_CARD_ROWS = 32

type Project = {
	id: string,
	key: string,
	name: string,
	cwd: string,
	session_name: string,
	session_id: number?,
	host: number?,
	expanded: boolean?,
}

type Registry = {
	projects: { Project },
	pinned_ids: { string }?,
}

type SidebarState = {
	visible: boolean,
	ratio: number,
}

local omp_by_cwd: { [string]: { any } } = {}
local omp_by_id: { [string]: any } = {}
local history_limits: { [string]: number } = {}
local omp_scan_now_ms: number = 0
local omp_scan_tern_ms: number = 0
local scanning_omp = false
local picking_folder = false
local refresh_timer: TimerHandle? = nil
local tab_canvas_cache: { [number]: number } = {}
local tab_open_lock: { [number]: number } = {}

type PaneOutcome = {
	state: "done" | "failed",
	unseen: boolean,
	at: number,
}

type EvaluatedStatus = {
	rank: number, -- 5=waiting, 4=working, 3=failed, 2=done, 1=idle
	kind: "waiting" | "working" | "failed" | "done" | "idle",
	icon: string,
	tone: string,
	text: string,
	unseen: boolean,
	is_agent: boolean,
}

local pane_outcomes: { [number]: PaneOutcome } = {}
local running_tick_timer: TimerHandle? = nil

-- In-memory snapshot for pure chrome formatters (< 0.1ms)
local cached_registry: Registry = { projects = {} }
local cached_sessions: { ManagedSession } = {}
local cached_current_session_name: string? = nil
local cached_agents: { AgentBlock } = {}
local cached_panes: { PaneInfo } = {}
local cached_tabs: { TabInfo } = {}
local cached_focused_pane: number? = nil
local function norm_path(p: string?): string
	if type(p) ~= "string" or p == "" then return "" end
	local s = p:gsub("\\", "/")
	if #s > 1 then s = s:gsub("/+$", "") end
	if tern.runtime.os == "windows" then s = s:lower() end
	return s
end

local function base_name(p: string): string
	local s = p:gsub("[\\/]+$", "")
	return s:match("([^\\/]+)$") or s
end

local function storage(fn: any, key: string, ...: any): any
	local ok, result = pcall(fn, key, ...)
	if not ok then
		local message = "Workspace storage " .. key .. ": " .. tostring(result)
		tern.log.warn(message)
		tern.timer(1, function(cx) if cx then cx:toast("error", "Workspace storage failed", message) end end)
		error(message)
	end
	return result
end

local function save_registry(reg: Registry)
	storage(tern.kv.set, REGISTRY_KEY, reg)
	cached_registry = reg
	pcall(tern.chrome.refresh)
end

local function clean_name(name: string): string
	return name:match("^%s*(.-)%s*$") or ""
end

local function project_name(cx: WindowCx, reg: Registry, value: string, except: Project?): string?
	local name = clean_name(value)
	if name == "" then
		cx:toast("error", "Project name required", "Enter a non-empty name.")
		return nil
	end
	local key = name:lower()
	for _, p in reg.projects do
		if p ~= except and p.name:lower() == key then
			cx:toast("error", "Project name already in use", p.name .. " — " .. p.cwd)
			return nil
		end
	end
	return name
end

-- 旧注册表允许重名。先保留所有原名，避免替另一个已有项目改名。
local function migrate_project_names(reg: Registry)
	local owners = {}
	local changed = false
	for _, p in reg.projects do
		local name = clean_name(p.name)
		if name == "" then name = base_name(p.cwd) end
		if name ~= p.name then p.name, changed = name, true end
		local key = name:lower()
		owners[key] = owners[key] or p
	end
	for _, p in reg.projects do
		if owners[p.name:lower()] ~= p then
			local n, name = 2, p.name
			repeat
				name = p.name .. " (" .. tostring(n) .. ")"
				n += 1
			until not owners[name:lower()]
			owners[name:lower()] = p
			p.name, changed = name, true
		end
	end
	if changed then save_registry(reg) end
end

local names_checked = false
local function load_registry(): Registry
	local val = storage(tern.kv.get, REGISTRY_KEY)
	if val == nil then val = { projects = {} } end
	assert(type(val) == "table" and type(val.projects) == "table", "Invalid project registry")
	if not names_checked then
		migrate_project_names(val)
		names_checked = true
	end
	cached_registry = val
	return val
end

local function load_sidebar(): SidebarState
	local val = storage(tern.kv.get, SIDEBAR_KEY) or {}
	return {
		visible = val.visible ~= false,
		ratio = if type(val.ratio) == "number" and val.ratio > 0.08 and val.ratio < 0.5 then val.ratio else 0.20,
	}
end

local function save_sidebar(st: SidebarState)
	storage(tern.kv.set, SIDEBAR_KEY, st)
end

local function find_project_by_key(reg: Registry, key: string): Project?
	for _, p in reg.projects do
		if p.key == key then return p end
	end
	return nil
end

local function find_project_by_id(reg: Registry, id: string): Project?
	for _, p in reg.projects do
		if p.id == id then return p end
	end
	return nil
end

local function is_sess_pinned(reg: Registry, sid: string): boolean
	if type(reg.pinned_ids) ~= "table" then return false end
	for _, id in reg.pinned_ids do
		if id == sid then return true end
	end
	return false
end

local function toggle_sess_pinned(reg: Registry, sid: string): boolean
	if type(reg.pinned_ids) ~= "table" then reg.pinned_ids = {} end
	local list = reg.pinned_ids :: { string }
	for i, id in list do
		if id == sid then
			table.remove(list, i)
			return false
		end
	end
	table.insert(list, 1, sid)
	return true
end

local function unpin_sess(reg: Registry, sid: string)
	if type(reg.pinned_ids) ~= "table" then return end
	local list = reg.pinned_ids :: { string }
	for i = #list, 1, -1 do
		if list[i] == sid then
			table.remove(list, i)
		end
	end
end

local function remove_sess_from_cache(sid: string)
	omp_by_id[sid] = nil
	for _, list in omp_by_cwd do
		if type(list) == "table" then
			for i = #list, 1, -1 do
				if tostring(list[i].id or "") == sid then
					table.remove(list, i)
				end
			end
		end
	end
end

local function find_project_by_session_name(reg: Registry, sname: string?): Project?
	if not sname or sname == "" then return nil end
	for _, p in reg.projects do
		if p.session_id and p.session_name == sname then return p end
	end
	return nil
end

local function session_roots(tabs: { TabInfo }, panes: { PaneInfo }): { [number]: { [string]: boolean } }
	local by_tab, roots = {}, {}
	for _, tab in tabs do
		by_tab[tab.id] = tab.session
		if tab.cwd and tab.cwd ~= "" then
			roots[tab.session] = roots[tab.session] or {}
			roots[tab.session][norm_path(tab.cwd)] = true
		end
	end
	for _, pane in panes do
		local id = pane.tab and by_tab[pane.tab]
		if id and pane.kind ~= "canvas" and pane.cwd and pane.cwd ~= "" then
			roots[id] = roots[id] or {}
			roots[id][norm_path(pane.cwd)] = true
		end
	end
	return roots
end

local function reconcile(cx: WindowCx, reg: Registry, sessions: { ManagedSession }, tabs: { TabInfo }?, panes: { PaneInfo }?)
	local bound: { [string]: ManagedSession } = {}
	local taken = {}
	-- 先保留完整绑定，再处理重启换 ID 和原生会话改名。
	for pass = 1, 3 do
		for _, p in reg.projects do
			if bound[p.id] then continue end
			for _, s in sessions do
				if taken[s.id] or (p.host and p.host ~= s.host) then continue end
				local same_id = p.session_id == s.id
				local same_name = p.session_name == s.name
				if (pass == 1 and same_id and same_name) or (pass == 2 and same_name) or (pass == 3 and same_id) then
					bound[p.id], taken[s.id] = s, true
					break
				end
			end
		end
	end

	local changed = false
	local roots = nil
	for _, p in reg.projects do
		local live = bound[p.id]
		-- 旧版曾清空绑定并创建 name-2。仅在原会话目录吻合时从副本迁回，不关闭副本。
		local base, suffix = p.session_name:match("^(.*)%-(%d+)$")
		local copy = base == p.name and (tonumber(suffix) or 0) >= 2
		if not live or copy then
			local candidate = nil
			for _, s in sessions do
				if taken[s.id] or (p.host and p.host ~= s.host) or s.name ~= p.name then continue end
				roots = roots or session_roots(tabs or cx.session:tabs(), panes or cx.session:panes())
				local dirs = roots[s.id]
				if (dirs and dirs[p.key]) or (not dirs and not live and not copy) then
					if candidate then candidate = nil; break end
					candidate = s
				end
			end
			if candidate then
				if live then taken[live.id] = nil end
				live, taken[candidate.id] = candidate, true
			end
		end
		if live then
			if p.session_id ~= live.id or p.host ~= live.host or p.session_name ~= live.name then
				p.session_id, p.host, p.session_name = live.id, live.host, live.name
				changed = true
			end
		elseif p.session_id then
			-- 启动时列表可能尚未完整；离线只清除活动 ID，保留跨重启的名称和主机。
			p.session_id = nil
			changed = true
		end
	end
	if changed then save_registry(reg) end
end

local function active_project(cx: WindowCx): Project?
	local ok, cur = pcall(function() return cx.sessions:current() end)
	if not ok or not cur then return nil end
	local reg = load_registry()
	reconcile(cx, reg, cx.sessions:list())
	for _, p in reg.projects do
		if p.session_id == cur.id then return p end
	end
	return nil
end

local function is_home_dir(cwd: string): boolean
	local home = norm_path(tern.getenv("USERPROFILE") or tern.getenv("HOME"))
	return home ~= "" and norm_path(cwd) == home
end

local function omp_command(cwd: string, sid: string?): string
	local parts = { "omp" }
	if is_home_dir(cwd) then
		table.insert(parts, "--allow-home")
	end
	if sid and sid ~= "" then
		table.insert(parts, "--resume")
		table.insert(parts, sid)
	else
		local id = ("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(ch)
			return string.format("%x", if ch == "y" then math.random(8, 11) else math.random(0, 15))
		end)
		table.insert(parts, "--session-id")
		table.insert(parts, id)
	end
	return table.concat(parts, " ")
end

local function is_sidebar_pane(cx: WindowCx, pane_id: number): boolean
	for _, c in cx.canvas:list() do
		if c.pane == pane_id and c.owner == OWNER then
			return true
		end
	end
	for _, cached_id in tab_canvas_cache do
		if cached_id == pane_id then
			return true
		end
	end
	return false
end

local function content_target(cx: WindowCx): number?
	local focused = cx.session:focused()
	if focused and not is_sidebar_pane(cx, focused) then
		return focused
	end
	local tab = if focused then cx.session:tab_of(focused) else nil
	for _, p in cx.session:panes() do
		if not is_sidebar_pane(cx, p.pane) and (tab == nil or p.tab == tab) then
			return p.pane
		end
	end
	return nil
end

local function sidebar_pane_in_current_tab(cx: WindowCx): number?
	local cur = cx.sessions:current()
	if not cur then return nil end
	local focused = cx.session:focused()
	local cur_tab = if focused then cx.session:tab_of(focused) else nil
	if not cur_tab then
		for _, tb in cx.session:tabs() do
			if tb.session == cur.id then
				cur_tab = tb.id
				break
			end
		end
	end
	if not cur_tab then return nil end
	for _, p in cx.session:panes() do
		if p.tab == cur_tab and is_sidebar_pane(cx, p.pane) then
			return p.pane
		end
	end
	return nil
end


local function focused_cwd(cx: WindowCx): string
	local target = content_target(cx)
	if target then
		local p = cx.session:pane(target)
		if p and type(p.cwd) == "string" and p.cwd ~= "" then
			return p.cwd
		end
	end
	return tern.getenv("USERPROFILE") or tern.getenv("HOME") or ""
end

local function ago(ts_ms: number?): string
	if type(ts_ms) ~= "number" or ts_ms <= 0 or omp_scan_now_ms <= 0 then return "" end
	local cur_epoch = omp_scan_now_ms + math.max(0, tern.now() - omp_scan_tern_ms)
	local diff = math.max(0, math.floor(cur_epoch - ts_ms))
	local m = math.floor(diff / 60000)
	if m < 1 then return "now" end
	if m < 60 then return tostring(m) .. "m" end
	local h = math.floor(m / 60)
	if h < 24 then return tostring(h) .. "h" end
	return tostring(math.floor(h / 24)) .. "d"
end

local function add_project(cx: WindowCx, cwd: string): Project?
	local key = norm_path(cwd)
	if key == "" then return nil end
	local reg = load_registry()
	reconcile(cx, reg, cx.sessions:list())
	local existing = find_project_by_key(reg, key)
	local name = if existing then existing.name else project_name(cx, reg, base_name(cwd), nil)
	if not name then return nil end
	local project: Project = existing or {
		id = tostring(math.floor(tern.now())) .. "-" .. tostring(#reg.projects + 1),
		key = key, name = name, cwd = cwd, session_name = "",
	}
	project.expanded = true
	local target = content_target(cx)
	local pane = target and cx.session:pane(target)
	local current = cx.sessions:current()
	if not project.session_id and current and pane and norm_path(pane.cwd) == key then
		local free = true
		for _, other in reg.projects do
			if other.session_id == current.id then free = false; break end
		end
		if free then
			project.session_id, project.host, project.session_name = current.id, current.host, current.name
		end
	end
	if not existing then table.insert(reg.projects, project) end
	save_registry(reg)
	cx:toast("success", if existing then "Project updated" else "Project added", project.name)
	return project
end

local function fmt_elapsed(ms: number): string
	local sec = math.max(1, math.floor(ms / 1000))
	if sec < 60 then return tostring(sec) .. "s" end
	local min = math.floor(sec / 60)
	if min < 60 then return tostring(min) .. "m" end
	return tostring(math.floor(min / 60)) .. "h"
end

local function eval_pane_status(p: PaneInfo, ag: AgentBlock?, focused_pane: number?): EvaluatedStatus
	local is_focused = (focused_pane ~= nil and p.pane == focused_pane)
	local is_agent = (ag ~= nil) or (p.kind == "agent")
	local outcome = pane_outcomes[p.pane]

	-- 1. Waiting for user confirmation / input
	if ag and ag.state == "waiting_input" then
		return {
			rank = 5,
			kind = "waiting",
			icon = "warn",
			tone = "warning",
			text = "",
			unseen = true,
			is_agent = true,
		}
	end

	-- 2. Actively running (agent working OR terminal command executing)
	if (ag and ag.state == "working") or (not is_agent and (p.busy == true or p.running ~= nil)) then
		local elapsed = if p.running and type(p.running.ms) == "number" and p.running.ms >= 1000
			then fmt_elapsed(p.running.ms)
			else ""
		return {
			rank = 4,
			kind = "working",
			icon = "activity",
			tone = "accent",
			text = elapsed,
			unseen = false,
			is_agent = is_agent,
		}
	end

	-- 3. Finished with failure
	local cmd_failed = (p.last ~= nil and p.last.status ~= 0 and p.alert == true)
	local proc_failed = (p.error ~= nil and p.error ~= "") or (p.exited ~= nil and p.exited ~= 0)
	if (outcome and outcome.state == "failed") or proc_failed or cmd_failed then
		local unseen = if outcome then outcome.unseen else (p.alert == true)
		return {
			rank = 3,
			kind = "failed",
			icon = "x",
			tone = "error",
			text = "",
			unseen = unseen,
			is_agent = is_agent,
		}
	end

	-- 4. Finished successfully
	local cmd_done_alert = (p.alert == true)
	if (outcome and outcome.state == "done") or cmd_done_alert then
		local unseen = if outcome then outcome.unseen else (p.alert == true)
		return {
			rank = 2,
			kind = "done",
			icon = "check",
			tone = "success",
			text = "",
			unseen = unseen,
			is_agent = is_agent,
		}
	end

	-- 5. Open & idle (distinguish Agent/OMP vs regular shell)
	if is_agent then
		return {
			rank = 1,
			kind = "idle",
			icon = "app-omp",
			tone = if is_focused then "accent" else "info",
			text = "",
			unseen = false,
			is_agent = true,
		}
	end
	return {
		rank = 1,
		kind = "idle",
		icon = "terminal",
		tone = if is_focused then "accent" else "info",
		text = "",
		unseen = false,
		is_agent = false,
	}
end

local statuses: { [number]: EvaluatedStatus } = {}
local counts: { [number]: { fail: number, wait: number, work: number, done_new: number } } = {}
local function update_snapshot(cx: WindowCx)
	load_registry()
	local ok_s, list = pcall(function() return cx.sessions:list() end)
	local ok_c, cur = pcall(function() return cx.sessions:current() end)
	if ok_c and cur then
		cached_current_session_name = cur.name
	else
		cached_current_session_name = nil
	end
	local ok_a, ags = pcall(function() return cx.agents:list() end)
	if ok_a and type(ags) == "table" then
		cached_agents = ags
	end
	local ok_p, panes = pcall(function() return cx.session:panes() end)
	if ok_p and type(panes) == "table" then
		cached_panes = panes
	end
	local ok_t, tabs = pcall(function() return cx.session:tabs() end)
	if ok_t and type(tabs) == "table" then
		cached_tabs = tabs
	end
	if ok_s and type(list) == "table" then
		cached_sessions = list
		reconcile(cx, cached_registry, list, cached_tabs, cached_panes)
	end
	cached_focused_pane = content_target(cx)
	local by_tab, by_pane = {}, {}
	for _, tab in cached_tabs do by_tab[tab.id] = tab.session end
	for _, ag in cached_agents do by_pane[ag.pane] = ag end
	table.clear(statuses)
	table.clear(counts)
	for _, pane in cached_panes do
		local sid = pane.tab and by_tab[pane.tab]
		if sid and (by_pane[pane.pane] or pane.kind == "agent") then
			local st = eval_pane_status(pane, by_pane[pane.pane], cached_focused_pane)
			statuses[pane.pane] = st
			local c = counts[sid] or { fail = 0, wait = 0, work = 0, done_new = 0 }
			if st.kind == "failed" then c.fail += 1
			elseif st.kind == "waiting" then c.wait += 1
			elseif st.kind == "working" then c.work += 1
			elseif st.kind == "done" and st.unseen then c.done_new += 1 end
			counts[sid] = c
		end
	end
	pcall(tern.chrome.refresh)
end

local tap_actions: { [string]: string } = {}
local function live_sessions(agents: { AgentBlock }, panes: { PaneInfo }): { [string]: boolean }
	local live = {}
	local function record(command: string?)
		if not command then return end
		local id = command:match("%-%-session%-id[=%s]+([%w_%-]+)")
			or command:match("%-%-resume[=%s]+([%w_%-]+)") or command:match("%-%-session[=%s]+([%w_%-]+)")
		if id then live[id] = true end
	end
	for _, agent in agents do record(agent.command) end
	for _, pane in panes do if pane.running then record(pane.running.line) end end
	return live
end

local function available_history(reg: Registry, proj: Project, live: { [string]: boolean }): { any }
	local result, rest = {}, {}
	for _, session in omp_by_cwd[proj.key] or {} do
		local id = tostring(session.id or "")
		if id ~= "" and not live[id] then
			table.insert(if is_sess_pinned(reg, id) then result else rest, session)
		end
	end
	for _, session in rest do table.insert(result, session) end
	return result
end

local function build_view(cx: WindowCx): Node
	table.clear(tap_actions)
	local reg, sessions = cached_registry, cached_sessions
	local cur_sess = cx.sessions:current()
	local live_by_id = {}
	for _, s in sessions do live_by_id[s.id] = s end

	local focused_content = cached_focused_pane

	local open_omp_sids = live_sessions(cached_agents, cached_panes)

	local panes_by_tab: { [number]: { PaneInfo } } = {}
	for _, p in cached_panes do
		if not is_sidebar_pane(cx, p.pane) then
			if p.tab then
				local bucket = panes_by_tab[p.tab]
				if not bucket then
					bucket = {}
					panes_by_tab[p.tab] = bucket
				end
				table.insert(bucket, p)
			end
		end
	end

	local tabs_by_sess: { [number]: { TabInfo } } = {}
	for _, tb in cached_tabs do
		local bucket = tabs_by_sess[tb.session]
		if not bucket then
			bucket = {}
			tabs_by_sess[tb.session] = bucket
		end
		table.insert(bucket, tb)
	end

	local root_items: { Node } = {}
	-- Compact header toolbar
	local head = ui.node("row", { key = "head", role = "ps.head" }, {
		ui.node("row", { key = "head-actions", role = "ps.head-actions" }, {
			ui.button("", { key = "add-project", icon = "plus", variant = "quiet", size = "sm", title = "Add project", actions = { click = "add-project" } }),
			ui.button("↻", { key = "refresh-all", variant = "quiet", size = "sm", title = "Refresh", actions = { click = "refresh-all" } }),
		}),
	})

	if #reg.projects == 0 then
		return ui.node("col", { role = "ps.root" }, {
			head,
			ui.text({ ui.span("Click + to add a project folder", "muted") }),
		})
	end

	for _, proj in reg.projects do
		local live_sess = proj.session_id and live_by_id[proj.session_id]
		local is_current = live_sess ~= nil and cur_sess ~= nil and live_sess.id == cur_sess.id
		local is_expanded = proj.expanded ~= false
		local sess_tabs = if live_sess then (tabs_by_sess[live_sess.id] or {}) else {}

		-- Aggregate every live pane (agent / terminal / tool) across this project's tabs
		table.sort(sess_tabs, function(a: TabInfo, b: TabInfo)
			return (a.position or 0) < (b.position or 0)
		end)

		local pane_entries: { { tb: TabInfo, p: PaneInfo, label: string, st: EvaluatedStatus } } = {}
		local c = live_sess and counts[live_sess.id]
		local wait_cnt, work_cnt = if c then c.wait else 0, if c then c.work else 0
		local fail_cnt, done_unseen_cnt = if c then c.fail else 0, if c then c.done_new else 0
		for _, tb in sess_tabs do
			local tpanes = panes_by_tab[tb.id] or {}
			table.sort(tpanes, function(a: PaneInfo, b: PaneInfo)
				return a.pane < b.pane
			end)
			for _, p in tpanes do
				local st = statuses[p.pane] or eval_pane_status(p, nil, focused_content)
				local label = p.title
				if not label or label == "" then label = p.program or tb.name or p.kind or "Terminal" end
				if tb.name and tb.name ~= "" and tb.name ~= label then label = tb.name .. " · " .. label end
				if not st.is_agent and p.kind ~= "terminal" then label ..= " · " .. (p.block or p.kind or "Block") end
				table.insert(pane_entries, { tb = tb, p = p, label = label, st = st })
			end
		end

		local p_val = ""
		local p_tone = "muted"
		local p_icon = if is_expanded then "folder-open" else "folder"
		local p_role = if is_current then "ps.proj-cur" elseif live_sess then "ps.proj" else "ps.proj-dormant"

		if fail_cnt > 0 then
			p_val = tostring(fail_cnt)
			p_tone = "error"
			p_icon = "x"
			p_role = "ps.proj-alert-bad"
		elseif wait_cnt > 0 then
			p_val = tostring(wait_cnt)
			p_tone = "warning"
			p_icon = "warn"
			p_role = "ps.proj-alert-warn"
		elseif work_cnt > 0 then
			p_val = tostring(work_cnt)
			p_tone = "accent"
			p_icon = "activity"
			p_role = "ps.proj-work"
		elseif done_unseen_cnt > 0 then
			p_val = tostring(done_unseen_cnt)
			p_tone = "success"
			p_icon = "check"
			p_role = "ps.proj-alert-ok"
		elseif is_current then
			p_val = ""
			p_tone = "accent"
		elseif live_sess then
			p_val = ""
			p_tone = "info"
		else
			p_val = ""
			p_tone = "muted"
		end

		local new_items: { any } = {
			{ id = "new-agent=" .. proj.id, label = "Agent", icon = "app-omp" },
			{ id = "new-term=" .. proj.id, label = "Terminal", icon = "terminal" },
			"-",
			{ id = "new-blk=" .. proj.id .. ":new_browser_block", label = "Browser", icon = "globe" },
			{ id = "new-blk=" .. proj.id .. ":new_note", label = "Note", icon = "pen" },
			{ id = "new-blk=" .. proj.id .. ":new_database", label = "Database", icon = "database" },
			{ id = "new-blk=" .. proj.id .. ":new_notebook", label = "Notebook", icon = "app-python" },
			{ id = "new-blk=" .. proj.id .. ":new_board_block", label = "Board", icon = "kanban" },
			{ id = "new-blk=" .. proj.id .. ":new_canvas_block", label = "Canvas", icon = "diagram" },
			{ id = "new-blk=" .. proj.id .. ":new_task_manager_block", label = "Task Manager", icon = "activity" },
			{ id = "new-blk=" .. proj.id .. ":new_screen_block", label = "Screen", icon = "monitor" },
			{ id = "new-blk=" .. proj.id .. ":new_git_block", label = "Git", icon = "branch" },
		}

		local proj_menu: { any } = {
			{ header = proj.name },
			{ id = "open=" .. proj.id, label = if live_sess then "Switch" else "Open", icon = "arrow-right" },
			{
				id = "new-sub=" .. proj.id,
				label = "New",
				icon = "plus",
				items = new_items,
			},
			"-",
			{ id = "rename=" .. proj.id, label = "Rename", icon = "pen" },
		}
		if live_sess and #sessions > 1 then
			table.insert(proj_menu, { id = "close-sess=" .. proj.id, label = "Close session", icon = "slash-circle" })
		end
		table.insert(proj_menu, { id = "del-proj=" .. proj.id, label = "Remove", icon = "trash", danger = true })

		local p_key = "p-" .. proj.id
		tap_actions[p_key] = "open=" .. proj.id
		tap_actions["ptog-" .. proj.id] = "toggle=" .. proj.id
		tap_actions["hmore-" .. proj.id] = "hist-more=" .. proj.id
		tap_actions["hless-" .. proj.id] = "hist-less=" .. proj.id
		local proj_item = ui.node("item", {
			key = p_key,
			role = p_role,
			label = proj.name,
			value = p_val,
			icon = p_icon,
			tone = p_tone,
			actions = {
				click = "open=" .. proj.id,
				menu = proj_menu,
			},
		})
		local proj_list = ui.node("list", {
			key = "pl-" .. proj.id,
			role = "ps.proj-list",
			selected = if is_current then ("main.pl-" .. proj.id .. "." .. p_key) else nil,
		}, { proj_item })

		local proj_acts = ui.node("row", { key = "pacts-" .. proj.id, role = "ps.proj-acts" }, {
			ui.node("menu", {
				key = "pnew-" .. proj.id,
				icon = "plus",
				trigger = "quiet",
				size = "sm",
				variant = "dense",
				align = "end",
				title = "New",
				items = new_items,
			}),
			ui.button("", {
				key = "ptog-" .. proj.id,
				icon = if is_expanded then "chev" else "chev-r",
				variant = "quiet",
				size = "sm",
				title = if is_expanded then "Collapse" else "Expand",
				actions = { click = "toggle=" .. proj.id },
			}),
		})

		table.insert(root_items, ui.node("row", {
			key = "prow-" .. proj.id,
			role = "ps.proj-row",
		}, { proj_list, proj_acts }))

		if is_expanded then
			local sub_items: { Node } = {}
			local has_live = #pane_entries > 0

			-- 1. Live opened panes (each split/tab conversation individually)
			for _, entry in pane_entries do
				local p = entry.p
				local st = entry.st
				local is_cur_pane = is_current and focused_content ~= nil and p.pane == focused_content

				local sub_role = "ps.sub-live"
				if st.kind == "waiting" then
					sub_role = "ps.sub-warn"
				elseif st.kind == "working" then
					sub_role = "ps.sub-work"
				elseif st.kind == "failed" then
					sub_role = if st.unseen then "ps.sub-unseen-bad" else "ps.sub-done-bad"
				elseif st.kind == "done" then
					sub_role = if st.unseen then "ps.sub-unseen-ok" else "ps.sub-done-ok"
				elseif is_cur_pane then
					sub_role = "ps.sub-live-cur"
				end

				local click_cmd = if is_current
					then ("focus-pane=" .. tostring(p.pane))
					else ("switch-tab=" .. proj.id .. ":" .. tostring(p.pane))
				tap_actions["pane-" .. tostring(p.pane)] = click_cmd

				table.insert(sub_items, ui.node("item", {
					key = "pane-" .. tostring(p.pane),
					role = sub_role,
					label = entry.label,
					value = st.text,
					icon = st.icon,
					tone = st.tone,
					actions = {
						click = click_cmd,
						menu = {
							{ header = entry.label },
							{ id = click_cmd, label = "Focus", icon = "arrow-right" },
							{ id = "close-pane=" .. tostring(p.pane), label = "Close", icon = "x", danger = true },
						},
					},
				}))
			end

			-- 2. Closed / dormant omp history (skip sessions already opened live; pinned first)
			local sorted_hist = available_history(reg, proj, open_omp_sids)

			local cur_limit = history_limits[proj.id] or MAX_HISTORY_TREE
			local limit = math.min(cur_limit, #sorted_hist)
			local shown_hist = 0
			for i = 1, limit do
				local sess = sorted_hist[i]
				local sid = tostring(sess.id or "")
				local title = tostring(sess.title or sid)
				local pinned = is_sess_pinned(reg, sid)
				tap_actions["h-" .. proj.id .. "-" .. sid] = "resume-omp=" .. proj.id .. ":" .. sid
				local when = ago(sess.updatedAt)
				shown_hist += 1

				local role_name = if pinned
					then (if has_live and shown_hist == 1 then "ps.sub-hist-pinned-first" else "ps.sub-hist-pinned")
					else (if has_live and shown_hist == 1 then "ps.sub-hist-first" else "ps.sub-hist")

				table.insert(sub_items, ui.node("item", {
					key = "h-" .. proj.id .. "-" .. sid,
					role = role_name,
					label = title,
					value = when,
					icon = if pinned then "pin" else "history",
					tone = if pinned then "info" else "muted",
					actions = {
						click = "resume-omp=" .. proj.id .. ":" .. sid,
						menu = {
							{ header = title },
							{ id = "resume-omp=" .. proj.id .. ":" .. sid, label = "Resume", icon = "arrow-right" },
							{ id = "pin-sess=" .. sid, label = if pinned then "Unpin" else "Pin", icon = "pin" },
							{ id = "rename-sess=" .. sid, label = "Rename", icon = "pen" },
							"-",
							{ id = "del-sess=" .. sid, label = "Delete", icon = "trash", danger = true },
						},
					},
				}))
			end

			if #sub_items > 0 then
				table.insert(root_items, ui.node("list", {
					key = "sub-" .. proj.id,
					role = "ps.sublist",
				}, sub_items))
			end

			if #sorted_hist > MAX_HISTORY_TREE then
				local remain = #sorted_hist - limit
				local ctrl_children: { Node } = {}
				if remain > 0 then
					table.insert(ctrl_children, ui.button("More (" .. tostring(remain) .. ")", {
						key = "hmore-" .. proj.id,
						variant = "quiet",
						size = "sm",
						actions = { click = "hist-more=" .. proj.id },
					}))
				else
					table.insert(ctrl_children, ui.text({ ui.span("All (" .. tostring(#sorted_hist) .. ")", "muted") }))
				end
				if cur_limit > MAX_HISTORY_TREE then
					table.insert(ctrl_children, ui.button("Collapse", {
						key = "hless-" .. proj.id,
						variant = "quiet",
						size = "sm",
						actions = { click = "hist-less=" .. proj.id },
					}))
				end
				table.insert(root_items, ui.node("row", {
					key = "hctrl-" .. proj.id,
					role = "ps.sub-hist-ctrl",
				}, ctrl_children))
			end

			if not has_live and shown_hist == 0 then
				table.insert(root_items, ui.node("list", {
					key = "subempty-" .. proj.id,
					role = "ps.sublist",
				}, {
					ui.node("item", {
						key = "empty-" .. proj.id,
						role = "ps.sub-empty",
						label = "Click + to start",
						disabled = true,
					}),
				}))
			end
		end
	end

	local list_node = ui.node("col", {
		key = "projects",
		role = "ps.list",
	}, root_items)

	return ui.node("col", { role = "ps.root" }, { head, list_node })
end

local function safe_set_canvas(cx: WindowCx, pane_id: number, view: Node)
	local ok, err = pcall(function() cx.canvas:set(pane_id, { view = view }) end)
	if not ok then
		tern.log.warn("tern-workspaces: canvas:set failed: " .. tostring(err))
	end
end

local function refresh_all_canvases(cx: WindowCx)
	local view: Node? = nil
	for _, c in cx.canvas:list() do
		if c.owner == OWNER then
			if not view then
				view = build_view(cx)
			end
			safe_set_canvas(cx, c.pane, view :: Node)
		end
	end
end

local function sync_sidebar(cx: WindowCx)
	update_snapshot(cx)
	local st = load_sidebar()
	local canvases = cx.canvas:list()
	local owned: { [number]: boolean } = {}
	local legacy_canvases: { number } = {}
	for _, c in canvases do
		if c.owner == OWNER then
			owned[c.pane] = true
		elseif c.owner == "tern-project-spaces" then
			table.insert(legacy_canvases, c.pane)
		end
	end
	for _, lp in legacy_canvases do
		pcall(function() cx.layout:close(lp) end)
	end

	if not st.visible then
		-- Our own close events must not be interpreted as user dismissals.
		tab_canvas_cache = {}
		tab_open_lock = {}
		for pane_id, _ in owned do
			pcall(function() cx.layout:close(pane_id) end)
		end
		return
	end

	local focused = cx.session:focused()
	local cur_tab = if focused then cx.session:tab_of(focused) else nil
	if not cur_tab then
		local tabs = cx.session:tabs()
		if #tabs > 0 then cur_tab = tabs[1].id end
	end
	if not cur_tab then return end

	local tab_canvases: { number } = {}
	for _, p in cx.session:panes() do
		if p.tab == cur_tab then
			if owned[p.pane] then
				table.insert(tab_canvases, p.pane)
			end
		end
	end
	if tab_canvas_cache[cur_tab] and not owned[tab_canvas_cache[cur_tab]] then
		tab_canvas_cache[cur_tab] = nil
	end
	local view = build_view(cx)
	if #tab_canvases > 0 then
		local primary = tab_canvases[1]
		tab_canvas_cache[cur_tab] = primary
		for i = 2, #tab_canvases do
			pcall(function() cx.layout:close(tab_canvases[i]) end)
		end
		safe_set_canvas(cx, primary, view)
	else
		local now_ms = tern.now()
		local last_open = tab_open_lock[cur_tab]
		if last_open and now_ms - last_open < 350 then
			return
		end
		local target = content_target(cx)
		if target then
			tab_open_lock[cur_tab] = now_ms
			local pane_id = cx.canvas:open({
				title = "Projects",
				view = view,
				how = "beside",
				target = target,
				dir = "left",
				ratio = st.ratio,
				focus = false,
			})
			if pane_id then
				tab_canvas_cache[cur_tab] = pane_id
			end
		end
	end
end

local function toggle_sidebar(cx: WindowCx)
	local st = load_sidebar()
	st.visible = not st.visible
	save_sidebar(st)
	sync_sidebar(cx)
end

local scan_pending = false
local last_skipped = 0
local function refresh_omp(cx: WindowCx?)
	if scanning_omp then scan_pending = true; return end
	local scanner = tern.plugin.dir .. "/scan-omp.mjs"
	local args = { "node", scanner, "--cache-dir=" .. tern.plugin.data .. "/history-index" }
	for _, sid in load_registry().pinned_ids or {} do table.insert(args, sid) end
	scanning_omp = true
	local started, err = pcall(tern.process.run, args, { timeout_ms = 8000 }, function(res, next_cx)
		scanning_omp = false
		if scan_pending then scan_pending = false; refresh_omp(next_cx); return end
		local valid = false
		if res.status == 0 and res.stdout ~= "" then
			local ok, decoded = pcall(tern.json.decode, res.stdout)
			if ok and type(decoded) == "table" and type(decoded.byCwd) == "table" then
				valid = true
				local skipped = tonumber(decoded.skipped) or 0
				if next_cx and skipped > 0 and skipped ~= last_skipped then
					next_cx:toast("error", "Incomplete OMP history", tostring(skipped) .. " files or directories could not be read")
				end
				last_skipped = skipped
				omp_by_cwd = decoded.byCwd
				local by_id: { [string]: any } = {}
				for _, list in decoded.byCwd do
					if type(list) == "table" then
						for _, sess in list do
							local sid = tostring(sess.id or "")
							if sid ~= "" then by_id[sid] = sess end
						end
					end
				end
				omp_by_id = by_id
				if type(decoded.nowMs) == "number" then
					omp_scan_now_ms = decoded.nowMs
					omp_scan_tern_ms = tern.now()
				end
			end
		end
		if next_cx then
			update_snapshot(next_cx)
			refresh_all_canvases(next_cx)
		else
			pcall(tern.chrome.refresh)
		end
		if not valid and next_cx then next_cx:toast("error", "History scan failed", res.stderr or "Check Node.js and session files") end
	end)
	if not started then
		scanning_omp, scan_pending = false, false
		if cx then cx:toast("error", "History scan failed", tostring(err)) end
	end
end

local function schedule_sync(cx: WindowCx)
	if refresh_timer then
		refresh_timer:cancel()
		refresh_timer = nil
	end
	refresh_timer = tern.timer(40, function(next_cx)
		refresh_timer = nil
		if next_cx then
			sync_sidebar(next_cx)
		end
	end)
end

local function ensure_project_session(cx: WindowCx, proj: Project): ManagedSession?
	local reg = load_registry()
	local sessions = cx.sessions:list()
	reconcile(cx, reg, sessions)
	local stored = find_project_by_id(reg, proj.id)
	if not stored then return nil end
	for _, s in sessions do
		if s.id == stored.session_id then
			if not s.current then cx.sessions:switch(s.id) end
			return s
		end
	end
	local current = cx.sessions:current()
	if not current or #sessions == 0 then error("Session list not ready") end
	if stored.host and stored.host ~= current.host then error("Switch to the project's host first") end
	local key = stored.name:lower()
	for _, s in sessions do
		if clean_name(s.name):lower() == key then
			error("Session name already in use: " .. stored.name .. ". Rename the project or the conflicting session.")
		end
	end
	local created = cx.sessions:create({ name = stored.name, cwd = stored.cwd })
	if created then
		stored.session_id, stored.host, stored.session_name = created.id, created.host, created.name
		save_registry(reg)
	end
	return created
end

local function in_project(cx: WindowCx, proj: Project, run: (ManagedSession) -> ())
	local ok, err = pcall(function()
		local session = ensure_project_session(cx, proj)
		local current = cx.sessions:current()
		if not session or not current or current.id ~= session.id then error("Session not active") end
		run(session)
	end)
	if not ok then cx:toast("error", "Project action failed", tostring(err)) end
	sync_sidebar(cx)
end

local function open_project(cx: WindowCx, proj: Project)
	in_project(cx, proj, function(s)
		if s.tabs == 0 and not cx.layout:new_tab({ cwd = proj.cwd }) then error("Cannot open tab") end
	end)
end

local function split_in_project(cx: WindowCx, proj: Project, command: string?)
	in_project(cx, proj, function(s)
		local launch = { cwd = proj.cwd, command = command }
		local target = content_target(cx) or sidebar_pane_in_current_tab(cx)
		if target then
			local pane = cx.session:pane(target)
			local valid = false
			for _, tab in cx.session:tabs() do
				if pane and tab.id == pane.tab and tab.session == s.id then valid = true; break end
			end
			if valid then
				local np = cx.layout:split(target, "right", launch)
				if not np then error("Cannot split pane") end
				cx.layout:focus(np)
				return
			end
		end
		if not cx.layout:new_tab(launch) then error("Cannot open tab") end
	end)
end

local function run_builtin_in_project(cx: WindowCx, proj: Project, cmd_id: string)
	in_project(cx, proj, function(s)
		if s.tabs == 0 and not cx.layout:new_tab({ cwd = proj.cwd }) then error("Cannot open tab") end
		local target = content_target(cx)
		if target then cx.layout:focus(target) end
		cx:command(cmd_id)
	end)
end

local function resume_omp_in_project(cx: WindowCx, proj: Project, sid: string)
	if not sid:match("^[%w_%-]+$") then cx:toast("error", "Invalid session ID", sid); return end
	split_in_project(cx, proj, omp_command(proj.cwd, sid))
end

local function browse_folder(cx: WindowCx)
	if picking_folder then return end
	if tern.runtime.os ~= "windows" then
		cx:prompt({ value = focused_cwd(cx), placeholder = "Project folder path", action = "Add" }):next(function(val, _err, next_cx)
			if val and val ~= "" and next_cx then
				add_project(next_cx, val)
				refresh_omp(next_cx)
				sync_sidebar(next_cx)
			end
		end)
		return
	end

	picking_folder = true
	local start_dir = focused_cwd(cx):gsub("'", "''")
	local ps_script = table.concat({
		"[Console]::OutputEncoding = [System.Text.Encoding]::UTF8;",
		"Add-Type -AssemblyName System.Windows.Forms;",
		"[System.Windows.Forms.Application]::EnableVisualStyles();",
		"$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; Width = 1; Height = 1; StartPosition = 'Manual'; Location = [System.Drawing.Point]::new(-32000,-32000) };",
		"$dlg = New-Object System.Windows.Forms.FolderBrowserDialog;",
		"$dlg.Description = 'Select a project folder';",
		"$dlg.UseDescriptionForTitle = $true;",
		"if (Test-Path -LiteralPath '" .. start_dir .. "') { $dlg.SelectedPath = '" .. start_dir .. "' };",
		"$res = $dlg.ShowDialog($owner);",
		"$owner.Dispose();",
		"if ($res -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\"`nTERN_PICKED_START:\" + $dlg.SelectedPath + \":TERN_PICKED_END`n\") }",
	}, " ")

	tern.process.run({ "pwsh", "-NoProfile", "-STA", "-Command", ps_script }, { timeout_ms = 120000 }, function(res, next_cx)
		picking_folder = false
		if not next_cx then return end
		local picked = (res.stdout or ""):match("TERN_PICKED_START:(.-):TERN_PICKED_END") or ""
		if res.status ~= 0 then
			next_cx:toast("error", "Folder picker failed", res.stderr or "Use manual path entry")
		elseif picked ~= "" then
			add_project(next_cx, picked)
			refresh_omp(next_cx)
			sync_sidebar(next_cx)
		end
	end)
end

local function open_add_picker(cx: WindowCx, preferred_dir: string?)
	local reg = load_registry()
	local existing_keys: { [string]: boolean } = {}
	for _, p in reg.projects do existing_keys[p.key] = true end

	local items: { PickItem } = {}
	if tern.runtime.os == "windows" then
		table.insert(items, { label = "Browse on Windows host…", id = "__browse__" })
	end

	local cur_dir = if preferred_dir and preferred_dir ~= "" then preferred_dir else focused_cwd(cx)
	local cur_key = norm_path(cur_dir)
	if cur_key ~= "" and not existing_keys[cur_key] then
		table.insert(items, {
			label = "📌 添加当前目录：" .. base_name(cur_dir),
			detail = cur_dir,
			id = "__cwd__:" .. cur_dir,
		})
	end

	local candidates: { { cwd: string, key: string, count: number, latest: number } } = {}
	for k, list in omp_by_cwd do
		if not existing_keys[k] and k ~= cur_key and type(list) == "table" and #list > 0 then
			local first = list[1]
			if type(first.cwd) == "string" and first.cwd ~= "" then
				table.insert(candidates, {
					cwd = first.cwd,
					key = k,
					count = #list,
					latest = tonumber(first.updatedAt) or 0,
				})
			end
		end
	end
	table.sort(candidates, function(a, b) return a.latest > b.latest end)
	for _, c in candidates do
		table.insert(items, {
			label = "🕒 " .. base_name(c.cwd) .. "  (" .. tostring(c.count) .. " 个 omp 会话)",
			detail = c.cwd,
			id = "__dir__:" .. c.cwd,
		})
	end

	table.insert(items, { label = "⌨️ 手动输入路径…", detail = "输入任意本地目录路径", id = "__manual__" })

	cx:pick({ items = items, placeholder = "添加项目文件夹…" }):next(function(choice, _err, next_cx)
		if not choice or not next_cx then return end
		local cid = tostring(choice.id or "")
		if cid == "__browse__" then
			browse_folder(next_cx)
		elseif cid == "__manual__" then
			next_cx:prompt({ value = cur_dir, placeholder = "输入项目目录路径", action = "添加项目" }):next(function(val, _e2, nx2)
				if val and val ~= "" and nx2 then
					add_project(nx2, val)
					refresh_omp(nx2)
					sync_sidebar(nx2)
				end
			end)
		else
			local dir = cid:match("^__cwd__:(.+)$")
			if dir then
				add_project(next_cx, dir)
				refresh_omp(next_cx)
				sync_sidebar(next_cx)
				return
			end
			dir = cid:match("^__dir__:(.+)$")
			if dir then
				add_project(next_cx, dir)
				refresh_omp(next_cx)
				sync_sidebar(next_cx)
			end
		end
	end)
end

local function open_omp_history_picker(cx: WindowCx, proj: Project)
	local hist = available_history(load_registry(), proj, live_sessions(cx.agents:list(), cx.session:panes()))
	if type(hist) ~= "table" or #hist == 0 then
		cx:toast("info", "暂无历史会话", proj.name .. " 下还没有可恢复的 omp 记录")
		return
	end
	local items: { PickItem } = {}
	local limit = math.min(#hist, MAX_HISTORY_PICK)
	for i = 1, limit do
		local sess = hist[i]
		local when = ago(sess.updatedAt)
		table.insert(items, {
			label = tostring(sess.title or sess.id or "omp"),
			detail = (if when ~= "" then (when .. " · ") else "") .. tostring(sess.id),
			id = tostring(sess.id),
		})
	end
	cx:pick({ items = items, placeholder = "Resume OMP session — " .. proj.name }):next(function(choice, _err, next_cx)
		if choice and next_cx and choice.id then
			resume_omp_in_project(next_cx, proj, tostring(choice.id))
		end
	end)
end

tern.css("project-tree", [[
@keyframes ps-spin {
	from { transform: rotate(0deg); }
	to { transform: rotate(360deg); }
}
[data-role='ps.root'] {
	gap: 4px;
}
[data-role='ps.head'] {
	align-items: center;
	justify-content: flex-end;
	padding: 2px 6px 4px 8px;
	border-bottom: 1px solid var(--l1);
}
[data-role='ps.head-actions'] {
	align-items: center;
	gap: 2px;
}
[data-role='ps.list'] {
	gap: 1px;
}
[data-role='ps.proj-row'] {
	align-items: center;
	gap: 2px;
	padding-right: 4px;
	border-radius: 5px;
	z-index: 1;
}
[data-role='ps.proj-row']:hover,
[data-role='ps.proj-row']:focus-within {
	z-index: 50;
}
[data-role='ps.proj-list'] {
	flex: 1;
	min-width: 0;
}
[data-role='ps.proj-acts'] {
	align-items: center;
	gap: 1px;
	flex-shrink: 0;
}
[data-role='ps.proj-acts'] .sf-button {
	color: var(--t3);
}
[data-role='ps.proj-row']:hover [data-role='ps.proj-acts'] .sf-button {
	color: var(--t1);
}
[data-role='ps.proj-acts'] .sf-menu.open,
[data-role='ps.proj-acts'] .sf-menu-pop {
	z-index: 200;
}
[data-role='ps.list'] .sf-item {
	padding-top: 3px;
	padding-bottom: 3px;
	border-radius: 5px;
}
[data-role='ps.list'] .sf-item-value {
	font-size: 11px;
}
[data-role='ps.list'] .sf-item[data-tone='accent'] .sf-item-value {
	color: var(--accent);
	font-weight: 600;
}
[data-role='ps.list'] .sf-item[data-tone='success'] .sf-item-value {
	color: var(--ok);
	font-weight: 600;
}
[data-role='ps.list'] .sf-item[data-tone='warning'] .sf-item-value {
	color: var(--warn);
	font-weight: 600;
}
[data-role='ps.list'] .sf-item[data-tone='error'] .sf-item-value {
	color: var(--bad);
	font-weight: 600;
}
[data-role='ps.list'] .sf-item[data-tone='muted'] .sf-item-value {
	color: var(--t4);
}
[data-role='ps.proj'] .sf-item-label,
[data-role='ps.proj-cur'] .sf-item-label,
[data-role='ps.proj-work'] .sf-item-label,
[data-role='ps.proj-alert-ok'] .sf-item-label,
[data-role='ps.proj-alert-warn'] .sf-item-label,
[data-role='ps.proj-alert-bad'] .sf-item-label {
	color: var(--t1);
	font-weight: 600;
}
[data-role='ps.proj-dormant'] {
	opacity: 0.52;
	filter: grayscale(0.6);
}
[data-role='ps.proj-dormant'] .sf-item-label {
	color: var(--t3);
	font-weight: 450;
}
[data-role='ps.proj-alert-bad'] {
	box-shadow: inset 2px 0 0 var(--bad);
	background: rgb(from var(--bad) r g b / 10%);
}
[data-role='ps.proj-alert-warn'] {
	box-shadow: inset 2px 0 0 var(--warn);
	background: rgb(from var(--warn) r g b / 9%);
}
[data-role='ps.proj-alert-ok'] {
	box-shadow: inset 2px 0 0 var(--ok);
	background: rgb(from var(--ok) r g b / 9%);
}
[data-role='ps.proj-work'] .sf-item-ic,
[data-role='ps.sub-work'] .sf-item-ic {
	width: 12px;
	height: 12px;
	border-radius: 50%;
	border: 1.8px solid rgb(from var(--accent) r g b / 24%);
	border-top-color: var(--accent);
	animation: ps-spin 0.8s linear infinite;
}
[data-role='ps.proj-work'] .sf-item-ic .ico,
[data-role='ps.sub-work'] .sf-item-ic .ico {
	opacity: 0;
}
@media (prefers-reduced-motion: reduce) {
	[data-role='ps.proj-work'] .sf-item-ic,
	[data-role='ps.sub-work'] .sf-item-ic {
		animation: none;
	}
}
[data-role='ps.sub-live'],
[data-role='ps.sub-live-cur'],
[data-role='ps.sub-work'],
[data-role='ps.sub-warn'],
[data-role='ps.sub-unseen-ok'],
[data-role='ps.sub-done-ok'],
[data-role='ps.sub-unseen-bad'],
[data-role='ps.sub-done-bad'],
[data-role='ps.sub-hist'],
[data-role='ps.sub-hist-first'],
[data-role='ps.sub-hist-pinned'],
[data-role='ps.sub-hist-pinned-first'],
[data-role='ps.sub-hist-more'],
[data-role='ps.sub-empty'] {
	padding-left: 20px;
}
[data-role='ps.sub-live'] .sf-item-label,
[data-role='ps.sub-live-cur'] .sf-item-label,
[data-role='ps.sub-work'] .sf-item-label {
	color: var(--t1);
}
[data-role='ps.sub-live-cur'] {
	background: rgb(from var(--accent) r g b / 10%);
}
[data-role='ps.sub-warn'] {
	box-shadow: inset 2px 0 0 var(--warn);
	background: rgb(from var(--warn) r g b / 10%);
}
[data-role='ps.sub-warn'] .sf-item-label {
	color: var(--warn);
}
[data-role='ps.sub-unseen-ok'] {
	box-shadow: inset 2px 0 0 var(--ok);
	background: rgb(from var(--ok) r g b / 11%);
}
[data-role='ps.sub-done-ok'] {
	box-shadow: inset 2px 0 0 rgb(from var(--ok) r g b / 45%);
}
[data-role='ps.sub-unseen-ok'] .sf-item-label,
[data-role='ps.sub-done-ok'] .sf-item-label {
	color: var(--ok);
}
[data-role='ps.sub-unseen-bad'] {
	box-shadow: inset 2px 0 0 var(--bad);
	background: rgb(from var(--bad) r g b / 12%);
}
[data-role='ps.sub-done-bad'] {
	box-shadow: inset 2px 0 0 rgb(from var(--bad) r g b / 50%);
}
[data-role='ps.sub-unseen-bad'] .sf-item-label,
[data-role='ps.sub-done-bad'] .sf-item-label {
	color: var(--bad);
}
[data-role='ps.sub-hist-first'],
[data-role='ps.sub-hist-pinned-first'] {
	margin-top: 3px;
	padding-top: 5px;
	border-top: 1px dashed var(--l1);
}
[data-role='ps.sub-hist'],
[data-role='ps.sub-hist-first'] {
	opacity: 0.56;
	filter: grayscale(0.75);
}
[data-role='ps.sub-hist'] .sf-item-label,
[data-role='ps.sub-hist-first'] .sf-item-label {
	color: var(--t3);
}
[data-role='ps.sub-hist-pinned'],
[data-role='ps.sub-hist-pinned-first'] {
	opacity: 0.80;
}
[data-role='ps.sub-hist-pinned'] .sf-item-label,
[data-role='ps.sub-hist-pinned-first'] .sf-item-label {
	color: var(--t2);
}
[data-role='ps.sub-hist-ctrl'] {
	align-items: center;
	justify-content: space-between;
	padding: 2px 6px 2px 20px;
	opacity: 0.72;
}
[data-role='ps.sub-hist-ctrl'] .sf-btn,
[data-role='ps.sub-hist-ctrl'] .sf-text {
	font-size: 11.5px;
	color: var(--t3);
}
]])

-- Canvas click & right-click menu actions
tern.on("canvas_action", function(ev: CanvasAction, cx: WindowCx): boolean?
	if ev.owner ~= OWNER then return nil end

	local act = if type(ev.act) == "string" and ev.act ~= "" and ev.act ~= "click" then ev.act else ""
	local val = if type(ev.value) == "string" and ev.value ~= "" then ev.value else ""
	local cmd = act
	if act == "" or act == "menu" or act == "select" then
		local key = tostring(ev.node or ""):match("([^.]+)$") or ""
		cmd = if val:find("=", 1, true) then val else tap_actions[key] or key
	elseif val ~= "" and not act:find("=", 1, true) then
		cmd = act .. "=" .. val
	end

	if cmd == "hide-sidebar" then
		local st = load_sidebar()
		st.visible = false
		save_sidebar(st)
		sync_sidebar(cx)
		return true
	elseif cmd == "refresh-all" then
		refresh_omp(cx)
		sync_sidebar(cx)
		return true
	elseif cmd == "add-project" then
		open_add_picker(cx, nil)
		return true
	end

	local verb, rest = cmd:match("^([^=]+)=(.+)$")
	if not verb or not rest then return false end
	local reg = load_registry()

	if verb == "toggle" then
		local p = find_project_by_id(reg, rest)
		if p then
			p.expanded = not (p.expanded ~= false)
			save_registry(reg)
			sync_sidebar(cx)
		end
		return true
	elseif verb == "open" then
		local p = find_project_by_id(reg, rest)
		if p then open_project(cx, p) end
		return true
	elseif verb == "new-term" then
		local p = find_project_by_id(reg, rest)
		if p then split_in_project(cx, p, nil) end
		return true
	elseif verb == "new-agent" or verb == "new-omp" then
		local p = find_project_by_id(reg, rest)
		if p then split_in_project(cx, p, omp_command(p.cwd, nil)) end
		return true
	elseif verb == "new-blk" then
		local pid, cmd_id = rest:match("^([^:]+):(.+)$")
		local p = if pid then find_project_by_id(reg, pid) else nil
		if p and cmd_id then
			run_builtin_in_project(cx, p, cmd_id)
		end
		return true
	elseif verb == "rename" then
		local p = find_project_by_id(reg, rest)
		if p then
			cx:prompt({ value = p.name, placeholder = "Project name", action = "Rename" }):next(function(new_val, _err, nx2)
				if new_val and nx2 then
					local r2 = load_registry()
					local p2 = find_project_by_id(r2, p.id)
					if p2 then
						local name = project_name(nx2, r2, new_val, p2)
						if not name or name == p2.name then return end
						p2.name = name
						save_registry(r2)
						sync_sidebar(nx2)
					end
				end
			end)
		end
		return true
	elseif verb == "close-sess" then
		local p = find_project_by_id(reg, rest)
		if p then
			local sessions = cx.sessions:list()
			reconcile(cx, reg, sessions)
			for _, s in sessions do
				if s.id == p.session_id and s.host == p.host then
					cx.sessions:close(s.id)
					break
				end
			end
			sync_sidebar(cx)
		end
		return true
	elseif verb == "del-proj" then
		for i, item in reg.projects do
			if item.id == rest then
				table.remove(reg.projects, i)
				save_registry(reg)
				break
			end
		end
		sync_sidebar(cx)
		return true
	elseif verb == "focus-pane" then
		local pane_id = tonumber(rest)
		if pane_id then
			pcall(function() cx.layout:focus(pane_id) end)
		end
		return true
	elseif verb == "close-pane" then
		local pane_id = tonumber(rest)
		if pane_id then
			pcall(function() cx.layout:close(pane_id) end)
			sync_sidebar(cx)
		end
		return true
	elseif verb == "switch-tab" then
		local pid, pane_str = rest:match("^([^:]+):?(.*)$")
		local p = if pid then find_project_by_id(reg, pid) else nil
		local target_pane = tonumber(pane_str)
		if p and target_pane then
			in_project(cx, p, function(s)
				local pane = cx.session:pane(target_pane)
				for _, tab in cx.session:tabs() do
					if pane and tab.id == pane.tab and tab.session == s.id then cx.layout:focus(target_pane); return end
				end
				error("Pane no longer available")
			end)
		end
		return true
	elseif verb == "resume-omp" then
		local pid, sid = rest:match("^([^:]+):(.+)$")
		local p = if pid then find_project_by_id(reg, pid) else nil
		if p and sid then
			resume_omp_in_project(cx, p, sid)
		end
		return true
	elseif verb == "hist-more" then
		history_limits[rest] = (history_limits[rest] or MAX_HISTORY_TREE) + MAX_HISTORY_TREE
		sync_sidebar(cx)
		return true
	elseif verb == "hist-less" then
		history_limits[rest] = nil
		sync_sidebar(cx)
		return true
	elseif verb == "pin-sess" then
		toggle_sess_pinned(reg, rest)
		save_registry(reg)
		sync_sidebar(cx)
		return true
	elseif verb == "rename-sess" then
		local sess = omp_by_id[rest]
		if sess and type(sess.file) == "string" then
			local cur_title = tostring(sess.title or rest)
			cx:prompt({ value = cur_title, placeholder = "Session title", icon = "pen", action = "Rename" }):next(function(new_val, _err, nx2)
				if not nx2 then return end
				local cleaned = if type(new_val) == "string" then new_val:gsub("%s+", " "):match("^%s*(.-)%s*$") else ""
				if cleaned and cleaned ~= "" and cleaned ~= cur_title then
					local mgr = tern.plugin.dir .. "/manage-omp.mjs"
					tern.process.run({ "node", mgr, "rename", sess.file, cleaned }, { timeout_ms = 5000 }, function(res, nx3)
						if res.status == 0 then
							sess.title = cleaned
							if nx3 then
								sync_sidebar(nx3)
								refresh_omp(nx3)
							end
						elseif nx3 then
							nx3:toast("error", "Rename failed", res.stderr or "")
						end
					end)
				end
			end)
		end
		return true
	elseif verb == "del-sess" then
		local sess = omp_by_id[rest]
		if sess and type(sess.file) == "string" then
			local title = tostring(sess.title or rest)
			cx:pick({
				placeholder = "Delete \"" .. title .. "\"?",
				icon = "trash",
				action = "Delete",
				items = {
					{ id = "cancel", label = "Cancel", icon = "x" },
					{ id = "confirm", label = "Delete permanently", detail = sess.file, icon = "trash" },
				},
			}):next(function(chosen, _err, nx2)
				if chosen and chosen.id == "confirm" and nx2 then
					local mgr = tern.plugin.dir .. "/manage-omp.mjs"
					tern.process.run({ "node", mgr, "delete", sess.file }, { timeout_ms = 5000 }, function(res, nx3)
						if res.status == 0 then
							local r2 = load_registry()
							unpin_sess(r2, rest)
							save_registry(r2)
							remove_sess_from_cache(rest)
							if nx3 then
								sync_sidebar(nx3)
								refresh_omp(nx3)
							end
						elseif nx3 then
							nx3:toast("error", "Delete failed", res.stderr or "")
						end
					end)
				end
			end)
		end
		return true
	end

	return false
end)

tern.on("canvas_resized", function(ev: CanvasResized, _cx: WindowCx)
	if ev.owner == OWNER and type(ev.sizes) == "table" and type(ev.sizes[1]) == "number" then
		local st = load_sidebar()
		local r = ev.sizes[1]
		if r > 0.08 and r < 0.5 then
			st.ratio = r
			save_sidebar(st)
		end
	end
end)

-- Native Status Bar Widget + Hover Card
tern.chrome.widget(WIDGET_ID, {
	name = "Projects",
	description = "Persistent project spaces, omp history, and sidebar toggle",
	icon = "folder",
	styles = { "text" },
	render = function(_pane: StatusPaneInfo?): WidgetView?
		local reg = cached_registry
		local live_by_id = {}
		for _, s in cached_sessions do live_by_id[s.id] = s end

		local total_fail, total_wait, total_work, total_done_new = 0, 0, 0, 0
		for _, proj in reg.projects do
			local c = proj.session_id and counts[proj.session_id]
			if c then
				total_fail += c.fail
				total_wait += c.wait
				total_work += c.work
				total_done_new += c.done_new
			end
		end
		local cur_proj = find_project_by_session_name(reg, cached_current_session_name)
		local text = if cur_proj then cur_proj.name else "Projects"
		local tone = if cur_proj then "ok" else "muted"
		local function summary(fail: number, wait: number, work: number, done: number): string
			local value = ""
			if fail > 0 then value ..= " ✖" .. tostring(fail) end
			if wait > 0 then value ..= " !" .. tostring(wait) end
			if work > 0 then value ..= " ●" .. tostring(work) end
			if done > 0 then value ..= " ✓" .. tostring(done) end
			return value
		end
		text ..= summary(total_fail, total_wait, total_work, total_done_new)
		if total_fail > 0 then tone = "bad"
		elseif total_wait > 0 then tone = "warn"
		elseif total_work > 0 then tone = "accent"
		elseif total_done_new > 0 then tone = "ok" end

		local card: { WidgetCardRow } = {}
		table.insert(card, {
			id = "__actions__",
			label = "Workspace",
			text = if cur_proj then cur_proj.name else (tostring(#reg.projects) .. " projects"),
			tone = if cur_proj then "accent" else "muted",
			actions = {
				{ id = "toggle_sb", label = "Sidebar" },
				{ id = "add", label = "+ Add" },
			},
		})

		for _, proj in reg.projects do
			if #card >= MAX_CARD_ROWS then break end
			local live = proj.session_id and live_by_id[proj.session_id]
			local is_cur = live ~= nil and cached_current_session_name ~= nil and live.name == cached_current_session_name
			local c = (proj.session_id and counts[proj.session_id]) or { fail = 0, wait = 0, work = 0, done_new = 0 }
			local st_lbl = if is_cur then "● Current" elseif live then "○ Live" else "· Idle"
			st_lbl ..= summary(c.fail, c.wait, c.work, c.done_new)
			table.insert(card, {
				id = "p:" .. proj.id,
				label = st_lbl,
				text = proj.name,
				tone = if c.fail > 0 then "bad" elseif c.wait > 0 then "warn" elseif c.work > 0 then "accent" elseif (c.done_new > 0 or is_cur) then "ok" else "muted",
				actions = if is_cur
					then { { id = "term", label = "+Term" }, { id = "omp", label = "+OMP" } }
					else { { id = "switch", label = "Switch" }, { id = "omp", label = "+OMP" } },
			})
		end

		return {
			text = text,
			icon = "folder",
			tone = tone,
			command = "plugin.tern-workspaces.toggle",
			card = card,
		}
	end,
})

tern.on("widget_action", function(ev: WidgetActionEvent, cx: WindowCx): boolean?
	if ev.widget ~= WIDGET_ID then return nil end
	if ev.row == "__actions__" then
		if ev.act == "toggle_sb" then
			toggle_sidebar(cx)
		elseif ev.act == "add" then
			open_add_picker(cx, nil)
		end
		return true
	end
	local pid = ev.row:match("^p:(.+)$")
	if pid then
		local proj = find_project_by_id(load_registry(), pid)
		if not proj then return true end
		if ev.act == "switch" then
			open_project(cx, proj)
		elseif ev.act == "term" then
			split_in_project(cx, proj, nil)
		elseif ev.act == "omp" then
			split_in_project(cx, proj, omp_command(proj.cwd, nil))
		end
		return true
	end
	return false
end)

-- Native Files Drawer Header Buttons (quick pin folder + toggle Projects tree)
tern.files.button({
	id = "toggle-projects",
	title = "Toggle Projects (Ctrl+Alt+B)",
	icon = "folder",
	run = function(_files: FilesInfo, cx: WindowCx)
		toggle_sidebar(cx)
	end,
})

tern.files.button({
	id = "pin-folder",
	title = "Add current folder as project",
	icon = "folder-plus",
	run = function(files: FilesInfo, cx: WindowCx)
		if files.root and files.root ~= "" then
			add_project(cx, files.root)
			local st = load_sidebar()
			st.visible = true
			save_sidebar(st)
			refresh_omp(cx)
			sync_sidebar(cx)
		else
			open_add_picker(cx, nil)
		end
	end,
})

tern.files.button({
	id = "history",
	title = "Resume OMP history",
	icon = "history",
	run = function(files: FilesInfo, cx: WindowCx)
		local root = norm_path(files.root)
		local project = if root == "" then active_project(cx) else find_project_by_key(load_registry(), root)
		if project then open_omp_history_picker(cx, project)
		else cx:toast("info", "Add this folder as a project first", files.root or "") end
	end,
})

tern.chrome.window_title(function(win: WindowInfo): string?
	local p = find_project_by_session_name(cached_registry, win.space)
	if not p then return nil end
	if win.tab and win.tab ~= "" then
		return "[" .. p.name .. "] — " .. tostring(win.tab)
	end
	return "[" .. p.name .. "]"
end)

-- Lifecycle Events
tern.on("window_start", function(cx)
	refresh_omp(cx)
	sync_sidebar(cx)
end)

local function ensure_running_ticker(cx: WindowCx)
	local has_running = false
	local agent_panes: { [number]: boolean } = {}
	for _, ag in cached_agents do
		agent_panes[ag.pane] = true
		if ag.state == "working" then
			has_running = true
			break
		end
	end
	if not has_running then
		for _, p in cached_panes do
			if
				not is_sidebar_pane(cx, p.pane)
				and not agent_panes[p.pane]
				and p.kind ~= "agent"
				and (p.busy == true or p.running ~= nil)
			then
				has_running = true
				break
			end
		end
	end
	if has_running and not running_tick_timer then
		running_tick_timer = tern.timer(2000, function(nx)
			running_tick_timer = nil
			if nx then
				update_snapshot(nx)
				refresh_all_canvases(nx)
				ensure_running_ticker(nx)
			end
		end)
	elseif not has_running and running_tick_timer then
		running_tick_timer:cancel()
		running_tick_timer = nil
	end
end

tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	refresh_omp(cx)
	if ev.result == "closed" then
		pane_outcomes[ev.pane] = nil
	elseif ev.result == "failed" then
		pane_outcomes[ev.pane] = {
			state = "failed",
			unseen = (ev.pane ~= cx.session:focused()),
			at = tern.now(),
		}
	elseif ev.result == "done" then
		pane_outcomes[ev.pane] = {
			state = "done",
			unseen = (ev.pane ~= cx.session:focused()),
			at = tern.now(),
		}
	elseif ev.result == "exited" then
		local p = cx.session:pane(ev.pane)
		local failed = p ~= nil and ((p.exited ~= nil and p.exited ~= 0) or (p.error ~= nil and p.error ~= ""))
		pane_outcomes[ev.pane] = {
			state = if failed then "failed" else "done",
			unseen = (ev.pane ~= cx.session:focused()),
			at = tern.now(),
		}
	end
	schedule_sync(cx)
end)

tern.on("agent_state", function(ev: AgentStateEvent, cx: WindowCx)
	if ev.new == "working" then
		pane_outcomes[ev.pane] = nil
	end
	schedule_sync(cx)
	tern.timer(60, function(nx)
		if nx then ensure_running_ticker(nx) end
	end)
end)

tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	local out = pane_outcomes[ev.pane]
	if out and out.unseen then
		out.unseen = false
	end
	schedule_sync(cx)
end)

-- Tern closes a tab before reporting the individual panes it contained.
tern.on("tab_closed", function(ev, _cx)
	tab_canvas_cache[ev.tab] = nil
	tab_open_lock[ev.tab] = nil
end)

tern.on("pane_closed", function(ev: any, cx: WindowCx)
	-- A closed pane is no longer in canvas:list(); use the last known owner.
	if type(ev) == "table" and type(ev.pane) == "number" then
		pane_outcomes[ev.pane] = nil
		for tab, pane in tab_canvas_cache do
			if pane == ev.pane then
				tab_canvas_cache[tab] = nil
				tab_open_lock[tab] = nil
				local st = load_sidebar()
				st.visible = false
				save_sidebar(st)
				schedule_sync(cx)
				return
			end
		end
	end
	refresh_omp(cx)
	schedule_sync(cx)
end)

for _, ev_name in { "tab_created", "session_ended" } do
	tern.on(ev_name, function(_ev, cx)
		schedule_sync(cx)
	end)
end

-- Strict Root-Locked Native Command Overrides
tern.override("new_tab", function(cx)
	local p = active_project(cx)
	if not p then return false end
	cx.layout:new_tab({ cwd = p.cwd })
	return true
end)

tern.override("new_shell_block", function(cx)
	local p = active_project(cx)
	if not p then return false end
	local target = content_target(cx)
	if target then
		cx.layout:split(target, "right", { cwd = p.cwd })
	else
		cx.layout:new_tab({ cwd = p.cwd })
	end
	return true
end)

tern.override("new_agent_block", function(cx)
	local p = active_project(cx)
	if not p then return false end
	local cmd = omp_command(p.cwd, nil)
	local target = content_target(cx)
	if target then
		local np = cx.layout:split(target, "right", { cwd = p.cwd, command = cmd })
		if np then cx.layout:focus(np) end
	else
		cx.layout:new_tab({ cwd = p.cwd, command = cmd })
	end
	return true
end)

tern.override("split_right", function(cx)
	local p = active_project(cx)
	if not p then return false end
	local target = content_target(cx)
	if target then
		cx.layout:split(target, "right", { cwd = p.cwd })
		return true
	end
	return false
end)

tern.override("split_down", function(cx)
	local p = active_project(cx)
	if not p then return false end
	local target = content_target(cx)
	if target then
		cx.layout:split(target, "down", { cwd = p.cwd })
		return true
	end
	return false
end)

-- Commands & Shortcuts
tern.command({
	id = "toggle",
	title = "Project Spaces: Toggle Projects View",
	icon = "folder",
	keys = { if tern.runtime.os == "macos" then "cmd+alt+b" else "ctrl+alt+b" },
	run = toggle_sidebar,
})

tern.command({
	id = "add_current",
	title = "Project Spaces: Add Project…",
	icon = "folder-plus",
	keys = { if tern.runtime.os == "macos" then "cmd+alt+a" else "ctrl+alt+a" },
	run = function(cx)
		open_add_picker(cx, nil)
	end,
})

tern.command({
	id = "history",
	title = "Project Spaces: Resume OMP History…",
	icon = "history",
	keys = { if tern.runtime.os == "macos" then "cmd+alt+h" else "ctrl+alt+h" },
	run = function(cx)
		local p = active_project(cx)
		if p then
			open_omp_history_picker(cx, p)
		else
			open_add_picker(cx, nil)
		end
	end,
})

tern.command({
	id = "switch_project",
	title = "Workspaces: Switch Project",
	icon = "folder",
	keys = { if tern.runtime.os == "macos" then "cmd+alt+p" else "ctrl+alt+p" },
	run = function(cx)
		local items: { PickItem } = {}
		for _, p in load_registry().projects do
			table.insert(items, { id = p.id, label = p.name, detail = p.cwd })
		end
		if #items == 0 then open_add_picker(cx, nil); return end
		cx:pick({ items = items, placeholder = "Switch project" }):next(function(choice, _, nx)
			if not choice or not nx then return end
			local project = find_project_by_id(load_registry(), choice.id)
			if project then open_project(nx, project) end
		end)
	end,
})

-- Restore the saved sidebar state on reload.
tern.timer(50, function(cx)
	if cx then
		refresh_omp(cx)
		sync_sidebar(cx)
	end
end)

tern.log.warn("tern-workspaces: booted (unified tree + native integration)")
