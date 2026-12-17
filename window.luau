--!strict
local REGISTRY_KEY = "registry:v1"
local LEGACY_SIDEBAR_KEY = "sidebar:v1"
local MAX_HISTORY_TREE = 8
local MAX_HISTORY_PICK = 24

type ShellLocation = { tab: number, pane: number, cwd: string }

type Project = {
	id: string,
	key: string,
	name: string,
	cwd: string,
	session_name: string,
	explicit_binding: boolean?,
	rejected_sessions: { [string]: boolean }?,
	session_id: number?,
	restore_shell: ShellLocation?,
	host: number?,
	expanded: boolean?,
}

type Registry = {
	projects: { Project },
	pinned_ids: { string }?,
}

local omp_by_cwd: { [string]: { any } } = {}
local omp_by_id: { [string]: any } = {}
local omp_id_by_file: { [string]: string } = {}
local history_limits: { [string]: number } = {}
local omp_scan_now_ms: number = 0
local omp_scan_tern_ms: number = 0
local scanning_omp = false
local picking_folder = false
local refresh_timer: TimerHandle? = nil

type PaneOutcome = {
	state: "done" | "failed",
	unseen: boolean,
}

type EvaluatedStatus = {
	kind: "waiting" | "working" | "failed" | "done" | "idle",
	icon: string,
	text: string,
	unseen: boolean,
	is_agent: boolean,
}

local pane_outcomes: { [number]: PaneOutcome } = {}
local working_since: { [number]: number } = {}
local running_tick_timer: TimerHandle? = nil

-- In-memory snapshot for pure chrome formatters (< 0.1ms)
local cached_registry: Registry = { projects = {} }
local cached_sessions: { ManagedSession } = {}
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

-- Report in the originating callback: a thrown handler error also produces
-- a native diagnostic, which can displace a deferred, actionable toast.
local last_read_error: string? = nil
local function read_failure(cx: WindowCx, detail: any)
	local message = tostring(detail):match("^[^\r\n]+") or tostring(detail)
	if message ~= last_read_error then cx:toast("error", "Could not read projects", message) end
	last_read_error = message
end

local function write_storage(cx: WindowCx, key: string, value: any): boolean
	local ok, err = pcall(tern.kv.set, key, value)
	if not ok then
		cx:toast("error", "Could not save projects", tostring(err):match("^[^\r\n]+"))
	end
	return ok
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

local function save_registry(cx: WindowCx, reg: Registry): boolean
	return write_storage(cx, REGISTRY_KEY, reg)
end

-- Reserve all original names before assigning suffixes to legacy duplicates.
local function migrate_project_names(reg: Registry): boolean
	local owners = {}
	local changed = false
	for _, p in reg.projects do
		local name = clean_name(p.name)
		if name == "" then name = clean_name(base_name(p.cwd)) end
		if name == "" then name = "Project" end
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
	return changed
end

local names_checked = false
local function load_registry(cx: WindowCx, background: boolean?): Registry?
	-- Coalesce background failures, but give each user action fresh feedback.
	if not background then last_read_error = nil end
	local ok, val = pcall(tern.kv.get, REGISTRY_KEY)
	if not ok then read_failure(cx, val); return nil end
	if val == nil then val = { projects = {} } end
	if type(val) ~= "table" or type(val.projects) ~= "table" then
		read_failure(cx, "Invalid project registry")
		return nil
	end
	for i, p in val.projects do
		if type(i) ~= "number" or type(p) ~= "table" or type(p.id) ~= "string"
			or type(p.cwd) ~= "string" or type(p.key) ~= "string" or type(p.name) ~= "string"
			or type(p.session_name) ~= "string" then
			read_failure(cx, "Invalid project record: " .. tostring(i))
			return nil
		end
	end
	last_read_error = nil
	if not names_checked then
		if migrate_project_names(val) and not save_registry(cx, val) then return nil end
		names_checked = true
	end
	return val
end

local function sidebar_key(cx: WindowCx): string
	return "sidebar:v2:" .. cx:window_key()
end

local function sidebar_visible(cx: WindowCx): boolean?
	local ok, val = pcall(tern.kv.get, sidebar_key(cx))
	if ok and val == nil then ok, val = pcall(tern.kv.get, LEGACY_SIDEBAR_KEY) end
	if not ok then read_failure(cx, val); return nil end
	return val == nil or val.visible ~= false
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

local function set_sess_pinned(cx: WindowCx, reg: Registry, sid: string, pinned: boolean): boolean
	if is_sess_pinned(reg, sid) == pinned then return true end
	local list = reg.pinned_ids or {}
	if pinned then
		table.insert(list, 1, sid)
	else
		for i = #list, 1, -1 do
			if list[i] == sid then table.remove(list, i) end
		end
	end
	reg.pinned_ids = list
	return save_registry(cx, reg)
end

local function forget_deleted(sid: string, revision: string)
	local session = omp_by_id[sid]
	if not session or session.revision ~= revision then return end
	omp_by_id[sid] = nil
	omp_id_by_file[norm_path(session.file)] = nil
	local list = omp_by_cwd[norm_path(session.cwd)]
	local index = table.find(list, session)
	if index then table.remove(list, index) end
end

-- Tern exposes current directories, not a session launch directory. Only
-- consider the original shell in the first tab, once. A later cd, split or
-- tab must never supply the evidence that a session previously lacked.
local initial_roots: { [number]: ShellLocation } = {}
local function observe_roots(tabs: { TabInfo }, panes: { PaneInfo })
	local first, shells = {}, {}
	for _, tab in tabs do
		if tab.position == 1 then first[tab.id] = tab.session end
	end
	for _, pane in panes do
		local id = pane.tab and first[pane.tab]
		if id and (pane.kind == "terminal" or pane.kind == "agent")
			and (not shells[id] or pane.pane < shells[id].pane) then
			shells[id] = pane
		end
	end
	for id, shell in shells do
		if not initial_roots[id] and shell.cwd and shell.cwd ~= "" then
			initial_roots[id] = { tab = shell.tab, pane = shell.pane, cwd = norm_path(shell.cwd) }
		end
	end
	return shells
end

-- The daemon restores the shell's last directory, not its launch directory.
-- Remember a subdirectory only while the original shell is verifiably bound.
local function remember_shell(p: Project, id: number, shell: PaneInfo?): boolean
	local origin = initial_roots[id]
	local saved = p.restore_shell
	if origin and shell and shell.tab == origin.tab and shell.pane == origin.pane then
		if not saved and shell.cwd == p.cwd then return false end
		local cwd = norm_path(shell.cwd)
		if cwd:sub(1, #p.key + 1) == p.key .. "/" then
			if type(saved) == "table" and saved.tab == origin.tab and saved.pane == origin.pane and saved.cwd == cwd then return false end
			p.restore_shell = { tab = origin.tab, pane = origin.pane, cwd = cwd }
			return true
		end
	end
	if not saved then return false end
	p.restore_shell = nil
	return true
end

-- IDs can be recycled on restart. Only trust an ID across renames and cwd
-- changes once this window has witnessed the binding.
local witnessed: { [string]: ManagedSession } = {}
local reloaded: { [string]: { id: number, host: number } }? = nil
local startup: { [string]: { id: number, host: number?, name: string, shell: ShellLocation? } } = {}
local first_snapshot = true
local function reconcile(cx: WindowCx, reg: Registry, sessions: { ManagedSession }, tabs: { TabInfo }?, panes: { PaneInfo }?): boolean
	-- Tern can show a transient session with the same name and cwd before
	-- restoring the daemon. It must not erase the pre-restart identity.
	if first_snapshot then
		for _, p in reg.projects do
			if p.session_id then
				startup[p.id] = { id = p.session_id, host = p.host, name = p.session_name, shell = p.restore_shell }
			end
		end
		first_snapshot = false
	end
	local bound: { [string]: ManagedSession } = {}
	local taken: { [number]: boolean } = {}
	local changed = false
	local shells = nil
	if tabs and panes then
		shells = observe_roots(tabs, panes)
	else
		for _, session in sessions do
			if not initial_roots[session.id] and session.tabs > 0 then
				shells = observe_roots(cx.session:tabs(), cx.session:panes())
				break
			end
		end
	end
	local function rooted(p: Project, identity: string | number): ManagedSession?
		local match = nil
		for _, s in sessions do
			if taken[s.id] or (p.host and p.host ~= s.host) then continue end
			if s.name ~= identity and s.id ~= identity then continue end
			local identity_key = tostring(s.host) .. ":" .. tostring(s.id)
			local origin, previous = initial_roots[s.id], startup[p.id]
			if not origin or (p.rejected_sessions and p.rejected_sessions[identity_key]) then continue end
			local saved = previous and previous.shell
			local restored = previous and previous.host == s.host and previous.name == s.name and previous.id == s.id
				and type(saved) == "table" and saved.tab == origin.tab and saved.pane == origin.pane
				and saved.cwd == origin.cwd and origin.cwd:sub(1, #p.key + 1) == p.key .. "/"
			if origin.cwd ~= p.key and not restored then
				-- A reload loses in-memory observations, not a known conflict.
				if not bound[p.id] and s.name == identity then
					local rejected = p.rejected_sessions or {}
					rejected[identity_key] = true
					p.rejected_sessions, changed = rejected, true
				end
				continue
			end
			if match then return nil end -- Ambiguous host in a legacy record.
			match = s
		end
		return match
	end

	-- A live rename wins even if another session now has the former name.
	for _, p in reg.projects do
		local known = witnessed[p.id] or (reloaded and reloaded[p.id])
		if type(known) ~= "table" or known.host ~= p.host or known.id ~= p.session_id then continue end
		for _, s in sessions do
			if s.id == known.id and s.host == known.host then
				bound[p.id], taken[s.id] = s, true
				break
			end
		end
	end
	reloaded = nil
	for _, p in reg.projects do
		if bound[p.id] or p.session_name == "" then continue end
		local restored = rooted(p, p.session_name)
		if restored then bound[p.id], taken[restored.id] = restored, true end
	end
	-- A rename just before shutdown can precede the next snapshot. Only
	-- recover its previous ID on the same host with matching directory evidence.
	for _, p in reg.projects do
		local previous = startup[p.id]
		if bound[p.id] or not previous or not p.host or p.host ~= previous.host then continue end
		local renamed = rooted(p, previous.id)
		if renamed then bound[p.id], taken[renamed.id] = renamed, true end
	end
	-- Older releases cleared bindings on partial startup, then created name-2.
	-- Repair only missing or stale identities, not an exact saved binding.
	for _, p in reg.projects do
		local live = bound[p.id]
		local previous = startup[p.id]
		if p.explicit_binding or (live and previous and live.host == previous.host and live.id == previous.id) then continue end
		local base, suffix = p.session_name:match("^(.*)%-(%d+)$")
		if p.session_name ~= "" and (base ~= p.name or (tonumber(suffix) or 0) < 2) then continue end
		local original = rooted(p, p.name)
		if original then
			if live then taken[live.id] = nil end
			bound[p.id], taken[original.id] = original, true
		end
	end

	for _, p in reg.projects do
		local live = bound[p.id]
		if live and p.rejected_sessions then p.rejected_sessions, changed = nil, true end
		if live and shells and remember_shell(p, live.id, shells[live.id]) then changed = true end
		if live and (p.session_id ~= live.id or p.host ~= live.host or p.session_name ~= live.name) then
			-- A user rename (even "name-2") must never be treated as a legacy copy.
			if p.session_name ~= live.name then p.explicit_binding = true end
			p.session_id, p.host, p.session_name = live.id, live.host, live.name
			changed = true
		elseif not live and p.session_id then
			p.session_id = nil
			changed = true
		end
	end
	if changed and not save_registry(cx, reg) then return false end
	witnessed = bound
	return true
end

local function active_project(cx: WindowCx): (Project?, boolean)
	local ok, cur = pcall(function() return cx.sessions:current() end)
	if not ok or not cur then return nil, true end
	local reg = load_registry(cx)
	if not reg or not reconcile(cx, reg, cx.sessions:list()) then return nil, false end
	for _, p in reg.projects do
		local live = witnessed[p.id]
		if live and live.id == cur.id and live.host == cur.host then return p, true end
	end
	return nil, true
end

local function is_home_dir(cwd: string): boolean
	local home = norm_path(tern.getenv("USERPROFILE") or tern.getenv("HOME"))
	return home ~= "" and norm_path(cwd) == home
end

-- Tern passes Launch.command to PowerShell on Windows and to the login
-- shell on Unix. Keep the entire path literal, including quotes and '$'.
local escaped_quote = if tern.runtime.os == "windows" then "''" else "'\\''"
local function quote_transcript(file: string): string
	if tern.runtime.os == "windows" then
		-- PowerShell also parses U+2018..U+201B as single quotes.
		file = file:gsub("\226\128[\152-\155]", "%0%0")
	end
	return "'" .. file:gsub("'", escaped_quote) .. "'"
end

local function omp_command(cwd: string, file: string?): string
	local parts = { "omp" }
	if is_home_dir(cwd) then
		table.insert(parts, "--allow-home")
	end
	if file then
		table.insert(parts, "--resume")
		-- Imported files and alternate OMP profiles need not share an ID index.
		table.insert(parts, quote_transcript(file))
	else
		local id = ("xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"):gsub("[xy]", function(ch)
			return string.format("%x", if ch == "y" then math.random(8, 11) else math.random(0, 15))
		end)
		table.insert(parts, "--session-id")
		table.insert(parts, id)
	end
	return table.concat(parts, " ")
end

local function content_target(cx: WindowCx): number?
	return cx.session:focused()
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

local function add_project(cx: WindowCx, cwd: string, host: number): Project?
	local key = norm_path(cwd)
	if key == "" then
		cx:toast("error", "Project name required", "Enter a folder path with a non-empty name.")
		return nil
	end
	local reg = load_registry(cx)
	if not reg or not reconcile(cx, reg, cx.sessions:list()) then return nil end
	local existing = find_project_by_key(reg, key)
	if existing and existing.host and existing.host ~= host then
		cx:toast("error", "Folder already registered on another host", existing.name)
		return nil
	end
	local name = if existing then existing.name else project_name(cx, reg, base_name(cwd), nil)
	if not name then return nil end
	local project: Project = existing or {
		id = tostring(math.floor(tern.now())) .. "-" .. tostring(#reg.projects + 1),
		key = key, name = name, cwd = cwd, session_name = "",
		host = host, explicit_binding = true,
	}
	local changed = not existing
	local target = content_target(cx)
	local pane = target and cx.session:pane(target)
	local current = cx.sessions:current()
	if not project.session_id and current and current.host == host and pane and norm_path(pane.cwd) == key
		and (project.session_name == "" or project.session_name == current.name) then
		local free = true
		for _, other in witnessed do
			if other.id == current.id and other.host == current.host then free = false; break end
		end
		if free then
			project.rejected_sessions = nil
			project.restore_shell = nil
			project.session_id, project.host, project.session_name = current.id, current.host, current.name
			project.explicit_binding = true
			changed = true
		end
	end
	if not existing then table.insert(reg.projects, project) end
	if changed and not save_registry(cx, reg) then return nil end
	if current and project.session_id == current.id and project.host == current.host then
		startup[project.id] = nil
		witnessed[project.id] = current
	end
	cx:toast("success", if existing then "Project already registered" else "Project added", project.name)
	return project
end

local function fmt_elapsed(ms: number): string
	local sec = math.max(0, math.floor(ms / 1000))
	if sec < 60 then return tostring(sec) .. "s" end
	local min = math.floor(sec / 60)
	if min < 60 then return tostring(min) .. "m" end
	return tostring(math.floor(min / 60)) .. "h"
end

local function mark_result_seen(pane: number?)
	local outcome = pane and pane_outcomes[pane]
	if outcome then outcome.unseen = false end
end

local function eval_pane_status(p: PaneInfo, ag: AgentBlock?): EvaluatedStatus
	local is_agent = (ag ~= nil) or (p.kind == "agent")
	-- An explicit turn result wins over a still-running command or a stale
	-- agent snapshot. Only the next active turn can supersede it.
	local outcome = if is_agent then pane_outcomes[p.pane] else nil
	if outcome then
		return {
			kind = outcome.state,
			icon = if outcome.state == "failed" then "x" else "check",
			text = "",
			unseen = outcome.unseen,
			is_agent = true,
		}
	end

	if ag and ag.state == "waiting_input" then
		return {
			kind = "waiting",
			icon = "warn",
			text = "",
			unseen = false,
			is_agent = true,
		}
	end

	if (ag and ag.state == "working") or (not is_agent and (p.busy == true or p.running ~= nil)) then
		local elapsed = if is_agent then tern.now() - working_since[p.pane] else p.running and p.running.ms
		return {
			kind = "working",
			icon = "activity",
			text = if elapsed then fmt_elapsed(elapsed) else "",
			unseen = false,
			is_agent = is_agent,
		}
	end

	-- A terminal alert can come from a command or a bell; it does not
	-- establish the result of an Agent turn.
	local alert = not is_agent and p.alert == true
	local failed = (p.error ~= nil and p.error ~= "") or (p.exited ~= nil and p.exited ~= 0)
		or (alert and p.last ~= nil and p.last.status ~= 0)
	if failed or alert then
		return {
			kind = if failed then "failed" else "done",
			icon = if failed then "x" else "check",
			text = "",
			unseen = alert,
			is_agent = is_agent,
		}
	end

	return {
		kind = "idle",
		icon = if is_agent then "app-omp" else "terminal",
		text = "",
		unseen = false,
		is_agent = is_agent,
	}
end

-- A daemon restore can deliver old tabs after window_start.
local function close_legacy_projects(cx: WindowCx)
	-- The split version only created Projects canvases. Tern retains their
	-- creator across reloads; titles also belong to unrelated user content.
	for _, canvas in cx.canvas:list() do
		if canvas.owner == tern.plugin.id or canvas.owner == "tern-project-spaces" then
			local ok, err = pcall(function() cx.layout:close(canvas.pane) end)
			if not ok then cx:toast("warning", "Could not close old Projects split", tostring(err)) end
		end
	end
end

local statuses: { [number]: EvaluatedStatus } = {}
local counts: { [number]: { [string]: number } } = {}
local function update_snapshot(cx: WindowCx): boolean
	local reg = load_registry(cx, true)
	if not reg then return false end
	cached_sessions = cx.sessions:list()
	local ok_a, ags = pcall(function() return cx.agents:list() end)
	if ok_a and type(ags) == "table" then
		cached_agents = ags
	end
	cached_panes = cx.session:panes()
	cached_tabs = cx.session:tabs()
	if not reconcile(cx, reg, cached_sessions, cached_tabs, cached_panes) then return false end
	cached_registry = reg
	local previous_focus = cached_focused_pane
	cached_focused_pane = content_target(cx)
	-- A layout change can be visible here before Tern sends its focus event.
	-- Acknowledge it before deriving either the row or the project counts.
	mark_result_seen(cached_focused_pane)
	if previous_focus ~= cached_focused_pane then tern.chrome.refresh() end
	local by_tab, by_pane = {}, {}
	for _, tab in cached_tabs do by_tab[tab.id] = tab.session end
	for _, ag in cached_agents do by_pane[ag.pane] = ag end
	table.clear(statuses)
	table.clear(counts)
	local checked_canvases = false
	for _, pane in cached_panes do
		if pane.block == "tern.canvas" and not checked_canvases then
			checked_canvases = true
			close_legacy_projects(cx)
		end
		local sid = pane.tab and by_tab[pane.tab]
		if sid and (by_pane[pane.pane] or pane.kind == "agent") then
			local agent = by_pane[pane.pane]
			if agent and agent.state == "working" and not working_since[pane.pane] and not pane_outcomes[pane.pane] then
				-- A window can first see an Agent mid-turn, e.g. after plugin reload.
				working_since[pane.pane] = tern.now()
			end
			local st = eval_pane_status(pane, agent)
			statuses[pane.pane] = st
			if st.kind ~= "idle" then
				local c = counts[sid] or {}
				c[st.kind] = (c[st.kind] or 0) + 1
				if st.unseen then c.unread = (c.unread or 0) + 1 end
				counts[sid] = c
			end
		end
	end
	pcall(tern.chrome.refresh)
	return true
end

local function desktop_host(cx: WindowCx): ManagedHost?
	for _, host in cx.hosts:list() do
		if host.kind == "local" then return host end
	end
	return nil
end

local function local_history(project: Project, host: ManagedHost?): boolean
	return host ~= nil and project.host == host.id and project.key == norm_path(project.cwd)
end

local current_files: { [number]: string } = {}
local function live_sessions(host: ManagedHost?, agents: { AgentBlock }, panes: { PaneInfo }): { [string]: boolean }
	local live = {}
	if not host then return live end
	local function record(pane: number, command: string?)
		if not table.find(host.panes, pane) then return end
		local file = current_files[pane]
		if file then
			-- An imported file may be named after a different UUID. Only the
			-- scanned header identifies it; the launch ID can be stale too.
			local id = omp_id_by_file[file]
			if not id and type(command) == "string" then
				-- --session-id reserves a new Agent before its first file is
				-- written. Never let it mask a real, unindexed conversation.
				local initial = command:match("%-%-session%-id[=%s]+([%w_%-]+)")
				if initial and not tern.fs.exists(file) then id = initial end
			end
			if id then live[id] = true end
			return
		end
		if type(command) ~= "string" then return end
		local path = command:match("%-%-resume%s+'(.+)'$")
		if path then
			local id = omp_id_by_file[norm_path(path:gsub(escaped_quote, "'"))]
			if id then live[id] = true end
			return
		end
		local id = command:match("%-%-session%-id[=%s]+([%w_%-]+)")
			or command:match("%-%-resume[=%s]+([%w_%-]+)") or command:match("%-%-session[=%s]+([%w_%-]+)")
		if id then live[id] = true end
	end
	for _, agent in agents do
		if agent.state ~= "exited" then record(agent.pane, agent.command) end
	end
	for _, pane in panes do if pane.running then record(pane.pane, pane.running.line) end end
	return live
end

local function available_history(reg: Registry, proj: Project, host: ManagedHost?, live: { [string]: boolean }): { any }
	if not local_history(proj, host) then return {} end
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

local function project_history(proj: Project, host: ManagedHost?, live: { [string]: boolean })
	local available = available_history(cached_registry, proj, host, live)
	local limit = history_limits[proj.id] or MAX_HISTORY_TREE
	local rows = {}
	for i = 1, math.min(#available, limit) do
		local session = available[i]
		local id = tostring(session.id)
		table.insert(rows, {
			id = id, title = tostring(session.title or id),
			duplicate = session.duplicate, revision = session.revision,
			when = ago(session.updatedAt), pinned = is_sess_pinned(cached_registry, id),
		})
	end
	return { rows = rows, remaining = #available - #rows, paged = limit > MAX_HISTORY_TREE }
end

local mounted = false
local clocks: { [EvaluatedStatus]: number } = {}
local ticking_model: any = nil
local terminal_links: { [string]: string } = {}
local observe_omp: (WindowCx, ((WindowCx) -> ())?, boolean?) -> ()

-- Visible elapsed labels and OMP's tiny terminal links share one tick.
-- A same-title /resume can change a link without a Tern title event.
local function tick(cx: WindowCx?)
	running_tick_timer = nil
	if not mounted or not ticking_model then
		ticking_model = nil
		table.clear(clocks)
		return
	end
	local now, changed = tern.now(), false
	for status, since in clocks do
		local text = fmt_elapsed(now - since)
		if text ~= status.text then
			status.text = text
			changed = true
		end
	end
	if changed then tern.ui.update("projects", ticking_model) end
	running_tick_timer = tern.timer(1000, tick)
	local switched = false
	for path, target in terminal_links do
		local ok, text = pcall(tern.fs.read, path, 16384)
		if not ok or text:match("^[^\n]*\n([^\r\n]+)") ~= target then
			terminal_links[path] = nil
			switched = true
		end
	end
	if switched and cx then observe_omp(cx) end
end

local function project_panes(session: ManagedSession, tabs: { TabInfo }, panes: { [number]: { PaneInfo } })
	local rows = {}
	table.sort(tabs, function(a, b) return (a.position or 0) < (b.position or 0) end)
	for _, tab in tabs do
		local location = "Tab " .. tostring(tab.position)
		if tab.name and tab.name ~= "" then location ..= ": " .. tab.name end
		for _, pane in panes[tab.id] or {} do
			local status = statuses[pane.pane] or eval_pane_status(pane, nil)
			if status.kind == "working" then
				local since = if status.is_agent then working_since[pane.pane] else pane.running and tern.now() - pane.running.ms
				if since then clocks[status] = since end
			end
			local kind = if status.is_agent then "Agent" else pane.block or pane.kind or "Block"
			if not pane.block then kind = kind:gsub("^%l", string.upper) end
			local label = pane.title
			if not label or label == "" then label = pane.program or kind end
			table.insert(rows, {
				id = table.concat({ session.host, session.id, tab.id, pane.pane }, ":"),
				label = label, focused = pane.pane == cached_focused_pane,
				location = if kind == label then location else kind .. " · " .. location,
				icon = if status.is_agent or pane.kind == "terminal" then status.icon
					elseif pane.kind == "canvas" then "canvas" else "box",
				status = status,
			})
		end
	end
	return rows
end

local function can_close(sessions: { ManagedSession }, target: ManagedSession): boolean
	for _, session in sessions do
		if session.host == target.host and session.id ~= target.id then return true end
	end
	return false
end

-- Menu order and allowed actions share one declaration. The view only
-- returns an ID; never execute an arbitrary command supplied by the UI.
local LAUNCH_MENU = {
	{ id = "new_agent_block", label = "Agent" },
	{ id = "new_shell_block", label = "Terminal" },
	{ id = "new_browser_block", label = "Browser", separator = true },
	{ id = "new_note", label = "Note" },
	{ id = "new_database", label = "Database" },
	{ id = "new_notebook", label = "Notebook" },
	{ id = "new_board_block", label = "Board" },
	{ id = "new_canvas_block", label = "Canvas" },
	{ id = "new_task_manager_block", label = "Task Manager" },
	{ id = "new_screen_block", label = "Screen" },
	{ id = "new_git_block", label = "Git" },
}

-- A native menu can outlive its session. Keep the binding the user actually saw.
local function launch_target(project: Project): string
	return project.id .. ":" .. tostring(project.host) .. ":" .. tostring(project.session_id)
end

-- Hiding unmounts the UI. Keep its viewport in this window, not in the registry.
local viewport = { top = 0, filter = "", filtered_top = 0 }

local function build_model(cx: WindowCx)
	table.clear(clocks)
	local tabs, panes = {}, {}
	for _, tab in cached_tabs do
		tabs[tab.session] = tabs[tab.session] or {}
		table.insert(tabs[tab.session], tab)
	end
	for _, pane in cached_panes do
		if pane.tab then
			panes[pane.tab] = panes[pane.tab] or {}
			table.insert(panes[pane.tab], pane)
		end
	end
	local host = desktop_host(cx)
	local live = live_sessions(host, cached_agents, cached_panes)
	local projects = {}
	for _, proj in cached_registry.projects do
		local session = witnessed[proj.id]
		local target = launch_target(proj)
		local expanded = proj.expanded ~= false
		table.insert(projects, {
			id = proj.id, name = proj.name, cwd = proj.cwd,
			launch_target = target,
			current = session ~= nil and session.current,
			live = session ~= nil, expanded = expanded,
			counts = session and counts[session.id],
			panes = if expanded and session then project_panes(session, tabs[session.id] or {}, panes) else {},
			history = if expanded then project_history(proj, host, live) else nil,
			close_target = if session and can_close(cached_sessions, session) then target else nil,
		})
	end
	local model = { projects = projects, launches = LAUNCH_MENU, viewport = viewport }
	ticking_model = if next(clocks) or next(terminal_links) then model else nil
	if ticking_model and not running_tick_timer then running_tick_timer = tern.timer(1000, tick) end
	return model
end

-- The daemon can assign a second window its own key after window_start.
-- Restore once per key, without treating background updates as user toggles.
local restored_window: string? = nil
local dispatch: (any, WindowCx) -> boolean?

local function unmount_sidebar()
	mounted = false
	tern.ui.unmount("projects")
end

local function sync_sidebar(cx: WindowCx, reveal: boolean?): boolean
	local window = cx:window_key()
	if restored_window ~= window then
		if not reveal then reveal = sidebar_visible(cx) end
		if reveal == nil then return false end
		if mounted and not reveal then unmount_sidebar() end
	end
	if not update_snapshot(cx) then return false end
	restored_window = window
	if mounted then tern.ui.update("projects", build_model(cx)); return true end
	if not reveal then return true end
	tern.ui.mount("projects", {
		ui = "projects", slot = "sidebar.panel", model = build_model(cx),
		event = dispatch,
		closed = function(reason, err, nx)
			mounted = false
			if reason == "failed" then nx:toast("error", "Projects unavailable", err) end
		end,
	})
	mounted = true
	return true
end

local function hide_sidebar(cx: WindowCx)
	if write_storage(cx, sidebar_key(cx), { visible = false }) then unmount_sidebar() end
end

-- AgentBlock.command never changes after launch. The daemon's file tracks
-- /resume in the same pane. A late background result mustn't undo a newer one.
local scan_history: (WindowCx) -> ()
local after_scan: { (WindowCx) -> () } = {}
local inspecting, applied = 0, 0
observe_omp = function(cx, done, refresh)
	inspecting += 1
	local request = inspecting
	local function apply(nx: WindowCx, files: { [number]: string })
		if request > applied then
			applied = request
			local changed = false
			for pane, path in files do if current_files[pane] ~= path then changed = true; break end end
			if not changed then
				for pane in current_files do if not files[pane] then changed = true; break end end
			end
			current_files = files
			-- Opening OMP can append to the transcript. Refresh its revision
			-- before offering the conversation that was just released.
			if changed then refresh = true end
		end
		if refresh then
			if done then table.insert(after_scan, done) end
			scan_history(nx)
		elseif done then
			done(nx)
		end
	end
	local active = false
	for _, agent in cx.agents:list() do
		if agent.state ~= "exited" then active = true; break end
	end
	if not active then
		for _, pane in cx.session:panes() do
			if pane.running and pane.running.line:match("%f[%w]omp%f[%W]") then active = true; break end
		end
	end
	if not active then apply(cx, {}); return end
	local args = { "tern", "inspect", "--json", "--window", cx:window_key() }
	local ok, err = pcall(tern.process.run, args, { timeout_ms = 3000 }, function(result, nx)
		if not nx then return end
		local parsed, state = pcall(tern.json.decode, result.stdout)
		if result.status ~= 0 or not parsed or type(state) ~= "table" or type(state.panes) ~= "table" then
			nx:toast("error", "Cannot check open OMP conversations", result.stderr)
			return
		end
		local files = {}
		local host = desktop_host(nx)
		for _, pane in state.panes do
			local file = pane.omp_session_file
			if host and table.find(host.panes, pane.pane) and type(pane.exited) ~= "number"
				and type(file) == "string" and file ~= "" then
				files[pane.pane] = norm_path(file)
			end
		end
		apply(nx, files)
	end)
	if not ok then cx:toast("error", "Cannot check open OMP conversations", tostring(err)) end
end

-- Only an explicit reveal may change the user's tab layout. A mounted
-- panel behind top tabs or tucked offscreen isn't a visible Projects tree.
local function show_sidebar(cx: WindowCx, toggle: boolean?)
	local top_tabs = cx.settings:get("tabs") == "Horizontal"
	local auto_hide = cx.settings:get("tabs_autohide")
	if toggle and mounted and not top_tabs and not auto_hide then hide_sidebar(cx); return end
	if top_tabs then cx:action("toggle_tab_orientation") end
	if auto_hide then cx:action("toggle_sidebar") end
	if not mounted or top_tabs or auto_hide then observe_omp(cx) end
	if sync_sidebar(cx, true) then write_storage(cx, sidebar_key(cx), { visible = true }) end
end

local function toggle_sidebar(cx: WindowCx)
	show_sidebar(cx, true)
end

local function with_history(cx: WindowCx, run: (WindowCx, Registry) -> ())
	observe_omp(cx, function(nx)
		local reg = load_registry(nx)
		if reg then run(nx, reg) end
	end)
end

local scan_pending = false
local last_skipped = 0
scan_history = function(cx)
	if scanning_omp then scan_pending = true; return end
	local reg = load_registry(cx, true)
	if not reg then table.clear(after_scan); return end
	local scanner = tern.plugin.dir .. "/scan-omp.mjs"
	local args = { "node", scanner, "--cache-dir=" .. tern.plugin.data .. "/history-index" }
	for _, sid in reg.pinned_ids or {} do table.insert(args, sid) end
	for _, file in current_files do table.insert(args, "--open=" .. file) end
	scanning_omp = true
	local started, err = pcall(tern.process.run, args, { timeout_ms = 8000 }, function(res, next_cx)
		scanning_omp = false
		if scan_pending and next_cx then scan_pending = false; scan_history(next_cx); return end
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
				local by_file: { [string]: string } = {}
				for _, list in decoded.byCwd do
					if type(list) == "table" then
						local titles = {}
						for _, sess in list do
							local sid = tostring(sess.id or "")
							if sid ~= "" then
								by_id[sid] = sess
								by_file[norm_path(sess.file)] = sid
							end
							local other = titles[sess.title]
							if other then
								other.duplicate, sess.duplicate = true, true
							else
								titles[sess.title] = sess
							end
						end
					end
				end
				omp_by_id, omp_id_by_file = by_id, by_file
				terminal_links = decoded.links
				if type(decoded.nowMs) == "number" then
					omp_scan_now_ms = decoded.nowMs
					omp_scan_tern_ms = tern.now()
				end
			end
		end
		if next_cx then
			sync_sidebar(next_cx)
		else
			pcall(tern.chrome.refresh)
		end
		if not valid and next_cx then next_cx:toast("error", "History scan failed", res.stderr or "Check Node.js and session files") end
		if #after_scan > 0 then
			local callbacks = after_scan
			after_scan = {}
			if valid and next_cx then
				for _, callback in callbacks do callback(next_cx) end
			end
		end
	end)
	if not started then
		scanning_omp, scan_pending = false, false
		table.clear(after_scan)
		if cx then cx:toast("error", "History scan failed", tostring(err)) end
	end
end

local function refresh_omp(cx: WindowCx)
	observe_omp(cx, nil, true)
end

local function schedule_sync(cx: WindowCx)
	if refresh_timer then return end
	refresh_timer = tern.timer(40, function(next_cx)
		refresh_timer = nil
		if next_cx then
			sync_sidebar(next_cx)
		end
	end)
end

local function ensure_project_session(cx: WindowCx, proj: Project): ManagedSession?
	local reg = load_registry(cx)
	if not reg then return nil end
	local sessions = cx.sessions:list()
	if not reconcile(cx, reg, sessions) then return nil end
	local stored = find_project_by_id(reg, proj.id)
	if not stored then error("Project no longer available") end
	local session = witnessed[stored.id]
	if session then
		if not session.current then cx.sessions:switch(session.id) end
		return session
	end
	local current = cx.sessions:current()
	if not current or #sessions == 0 then error("Session list not ready") end
	if stored.host and stored.host ~= current.host then error("Switch to the project's host first") end
	local key = stored.name:lower()
	for _, s in sessions do
		if s.host == current.host and clean_name(s.name):lower() == key then
			error("Session name already in use: " .. stored.name .. ". Rename the project or the conflicting session.", 0)
		end
	end
	local created = cx.sessions:create({ name = stored.name, cwd = stored.cwd })
	if created then
		stored.session_id, stored.host, stored.session_name = created.id, created.host, created.name
		stored.rejected_sessions = nil
		stored.restore_shell = nil
		stored.explicit_binding = true
		if not save_registry(cx, reg) then return nil end
		-- Launchers validate their original selection against the resulting session.
		proj.session_id, proj.host, proj.session_name = created.id, created.host, created.name
		startup[stored.id] = nil
		witnessed[stored.id] = created
	end
	return created
end

local function in_project(cx: WindowCx, proj: Project, run: (ManagedSession) -> ())
	local ok, err = pcall(function()
		local session = ensure_project_session(cx, proj)
		if not session then return end
		local current = cx.sessions:current()
		if not current or current.id ~= session.id or current.host ~= session.host then error("Session not active") end
		run(session)
	end)
	if not ok then cx:toast("error", "Project action failed", tostring(err)) end
	sync_sidebar(cx)
end

local function open_project(cx: WindowCx, proj: Project?)
	if not proj then
		cx:toast("error", "Project no longer available", "Refresh Projects and choose a project again.")
		sync_sidebar(cx)
		return
	end
	in_project(cx, proj, function(s)
		if s.tabs == 0 and not cx.layout:new_tab({ cwd = proj.cwd }) then error("Cannot open tab") end
	end)
end

local function split_target(cx: WindowCx, session: ManagedSession): number?
	local target = content_target(cx)
	if not target then return nil end
	local pane = cx.session:pane(target)
	if not pane or not pane.tab or pane.floating or pane.parked then return nil end
	for _, tab in cx.session:tabs() do
		if tab.id == pane.tab and tab.session == session.id and tab.pane == target then return target end
	end
	return nil
end

local function launch_in_project(cx: WindowCx, proj: Project, start: (number?) -> ())
	local host: ManagedHost? = nil
	for _, machine in cx.hosts:list() do
		if machine.id == proj.host or (not proj.host and machine.current and machine.kind == "local") then
			host = machine
			break
		end
	end
	if not host or host.state ~= "connected" or (not host.current and not proj.session_id) then
		cx:toast("error", "Project host unavailable", "Connect to the project's host and try again.")
		return
	end
	if host.kind == "local" and not tern.fs.exists(proj.cwd .. "/.") then
		cx:toast("error", "Project folder unavailable", proj.cwd)
		return
	end
	local host_id = host.id
	in_project(cx, proj, function(s)
		if s.host ~= host_id or s.id ~= proj.session_id then error("Project binding changed") end
		start(split_target(cx, s))
	end)
end

type Placement = "right" | "down" | "tab"

local function split_in_project(cx: WindowCx, proj: Project, command: string?, placement: Placement?)
	-- Creating a session already opens the requested shell in its first tab.
	local first_shell = not proj.session_id and not command
	launch_in_project(cx, proj, function(target)
		if first_shell and target then return end
		local launch = { cwd = proj.cwd, command = command }
		if target and placement ~= "tab" then
			local pane = cx.layout:split(target, placement or "right", launch)
			if not pane then error("Cannot split pane") end
			cx.layout:focus(pane)
		elseif not cx.layout:new_tab(launch) then
			error("Cannot open tab")
		end
	end)
end

local function run_builtin_in_project(cx: WindowCx, proj: Project, cmd_id: string)
	launch_in_project(cx, proj, function(target)
		local needs_root = cmd_id == "new_notebook" or cmd_id == "new_git_block" or cmd_id == "new_board_block"
		local pane = target and cx.session:pane(target)
		if pane and (not needs_root or norm_path(pane.cwd) == proj.key) then
			cx:command(cmd_id)
			return
		end

		-- Native New commands use the focused directory. A service-less block
		-- preserves Tern's file naming and discovery without running shell startup.
		local launch = { block = "tern-workspaces.launch", cwd = proj.cwd }
		local context = if target then cx.layout:split(target, "right", launch) else cx.layout:new_tab(launch)
		if not context then error("Project launch context unavailable on this host") end
		local ok, err = pcall(function()
			cx.layout:focus(context)
			local root = cx.session:pane(context)
			if not root or not root.focused or norm_path(root.cwd) ~= proj.key then error("Project folder unavailable") end
			cx:command(cmd_id)
		end)
		cx.layout:close(context)
		if not ok then error(err) end
	end)
end

local function register_folder(cx: WindowCx, cwd: string, host: number)
	if not add_project(cx, cwd, host) then return end
	show_sidebar(cx)
	refresh_omp(cx)
end

local function browse_folder(cx: WindowCx, host: number)
	if picking_folder then return end
	picking_folder = true
	local ps_script = table.concat({
		"[Console]::OutputEncoding = [System.Text.Encoding]::UTF8;",
		"Add-Type -AssemblyName System.Windows.Forms;",
		"[System.Windows.Forms.Application]::EnableVisualStyles();",
		"$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; Width = 1; Height = 1; StartPosition = 'Manual'; Location = [System.Drawing.Point]::new(-32000,-32000) };",
		"$dlg = New-Object System.Windows.Forms.FolderBrowserDialog;",
		"$dlg.Description = 'Select a project folder';",
		"$dlg.UseDescriptionForTitle = $true;",
		"if (Test-Path -LiteralPath $env:TERN_PROJECT_FOLDER) { $dlg.SelectedPath = $env:TERN_PROJECT_FOLDER };",
		"$res = $dlg.ShowDialog($owner);",
		"$owner.Dispose();",
		"if ($res -eq [System.Windows.Forms.DialogResult]::OK) { [Console]::Out.Write(\"`nTERN_PICKED_START:\" + $dlg.SelectedPath + \":TERN_PICKED_END`n\") }",
	}, " ")

	local options = { env = { TERN_PROJECT_FOLDER = focused_cwd(cx) }, timeout_ms = 120000 }
	local started, err = pcall(tern.process.run, { "pwsh", "-NoProfile", "-STA", "-Command", ps_script }, options, function(res, next_cx)
		picking_folder = false
		if not next_cx then return end
		local picked = (res.stdout or ""):match("TERN_PICKED_START:(.-):TERN_PICKED_END") or ""
		if res.status ~= 0 then
			next_cx:toast("error", "Folder picker failed", res.stderr or "Use manual path entry")
		elseif picked ~= "" then
			register_folder(next_cx, picked, host)
		end
	end)
	if not started then
		picking_folder = false
		cx:toast("error", "Folder picker failed", tostring(err))
	end
end

local function open_add_picker(cx: WindowCx, preferred_dir: string?)
	local host = cx.hosts:current().id
	-- The Windows picker and OMP index live on the desktop, even while
	-- the current terminal and manual path entry target a remote host.
	local local_machine = desktop_host(cx)
	local desktop = local_machine and local_machine.id
	local reg = load_registry(cx)
	if not reg then return end
	local existing_keys: { [string]: boolean } = {}
	for _, p in reg.projects do existing_keys[p.key] = true end

	local items: { PickItem } = {}
	if desktop and tern.runtime.os == "windows" then
		table.insert(items, { label = "Browse on Windows host…", icon = "folder", id = "browse" })
	end

	local cur_dir = if preferred_dir and preferred_dir ~= "" then preferred_dir else focused_cwd(cx)
	local cur_key = norm_path(cur_dir)
	if cur_key ~= "" and not existing_keys[cur_key] then
		table.insert(items, {
			label = "添加当前目录：" .. base_name(cur_dir),
			detail = cur_dir, icon = "folder-plus", cwd = cur_dir, host = host,
		})
	end

	local candidates: { { cwd: string, count: number, latest: number } } = {}
	for k, list in omp_by_cwd do
		if desktop and not existing_keys[k] and k ~= cur_key and type(list) == "table" and #list > 0 then
			local first = list[1]
			if type(first.cwd) == "string" and first.cwd ~= "" then
				table.insert(candidates, {
					cwd = first.cwd,
					count = #list,
					latest = tonumber(first.updatedAt) or 0,
				})
			end
		end
	end
	table.sort(candidates, function(a, b) return a.latest > b.latest end)
	for _, c in candidates do
		table.insert(items, {
			label = base_name(c.cwd) .. "  (" .. tostring(c.count) .. " 个 OMP 会话)",
			detail = c.cwd, icon = "history", cwd = c.cwd, host = desktop,
		})
	end

	table.insert(items, { label = "手动输入路径…", detail = "输入本地或远程项目目录路径", icon = "pen", id = "manual" })

	cx:pick({ items = items, placeholder = "添加项目文件夹…" }):next(function(choice, _err, next_cx)
		if not choice or not next_cx then return end
		if choice.id == "browse" and desktop then
			browse_folder(next_cx, desktop)
		elseif choice.id == "manual" then
			next_cx:prompt({ value = cur_dir, placeholder = "输入项目目录路径", action = "添加项目" }):next(function(val, _e2, nx2)
				if val and nx2 then register_folder(nx2, clean_name(val), host) end
			end)
		elseif choice.cwd then
			register_folder(next_cx, choice.cwd, choice.host)
		end
	end)
end

local manage_history: (WindowCx, Registry, string, string) -> ()

local function show_history_picker(cx: WindowCx, reg: Registry, proj: Project)
	local host = desktop_host(cx)
	if not local_history(proj, host) then
		cx:toast("info", "OMP history is local only", proj.name)
		return
	end
	local hist = available_history(reg, proj, host, live_sessions(host, cx.agents:list(), cx.session:panes()))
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
			id = proj.id .. ":" .. sess.id .. ":" .. sess.revision,
		})
	end
	cx:pick({ items = items, placeholder = "Resume OMP session — " .. proj.name }):next(function(choice, _err, next_cx)
		if choice and next_cx and choice.id then
			with_history(next_cx, function(nx, latest) manage_history(nx, latest, "resume-omp", choice.id) end)
		end
	end)
end

local function open_omp_history_picker(cx: WindowCx, proj: Project)
	with_history(cx, function(nx, reg)
		local latest = find_project_by_id(reg, proj.id)
		if latest and latest.host == proj.host and latest.key == proj.key then
			show_history_picker(nx, reg, latest)
		else
			nx:toast("error", "Project changed", "Refresh Projects and select the project again.")
		end
	end)
end

local history_actions = {
	["resume-omp"] = "Resume",
	["pin-sess"] = "Pin", ["unpin-sess"] = "Unpin", ["rename-sess"] = "Rename", ["del-sess"] = "Delete",
}

manage_history = function(cx, reg, verb, target)
	local pid, sid, revision = target:match("^([^:]+):([^:]+):(%x+)$")
	local failure = if verb == "resume-omp" then "Cannot resume OMP conversation" else history_actions[verb] .. " failed"
	local function reject(nx: WindowCx, reason: string)
		nx:toast("error", failure, reason)
		refresh_omp(nx)
	end
	local function resolve(nx: WindowCx, registry: Registry)
		local project = pid and find_project_by_id(registry, pid)
		local session = sid and omp_by_id[sid]
		local host = desktop_host(nx)
		if project and local_history(project, host) and session and norm_path(session.cwd) == project.key then
			if live_sessions(host, nx.agents:list(), nx.session:panes())[sid] then
				reject(nx, "This conversation is already open.")
				return nil
			end
			if session.revision == revision then return session, project end
		end
		reject(nx, "Conversation changed. Refresh history and select it again.")
		return nil
	end
	local function run(now: WindowCx, registry: Registry, title: string?)
		local session = resolve(now, registry)
		if not session then return end
		local op = if verb == "rename-sess" then "rename" elseif verb == "del-sess" then "delete" else "check"
		-- Never unlink a pinned file if its pin store is already unwritable.
		-- Preserve the pin until the file operation itself has succeeded.
		if op == "delete" and is_sess_pinned(registry, sid) then
			local ok, err = pcall(tern.kv.set, REGISTRY_KEY, registry)
			if not ok then
				now:toast("error", "Could not save projects", "Cannot remove this pin: " .. tostring(err))
				return
			end
		end
		local args = { "node", tern.plugin.dir .. "/manage-omp.mjs", op, session.file, revision }
		if title then table.insert(args, title) end
		local started, err = pcall(tern.process.run, args, { timeout_ms = 5000 }, function(res, nx)
			if not nx then return end
			if res.status ~= 0 then
				reject(nx, if res.stderr ~= "" then res.stderr else "History operation interrupted. Refresh history and try again.")
				return
			end
			if op ~= "check" then
				if op == "delete" then
					forget_deleted(sid, revision)
					local latest = load_registry(nx)
					if not latest or not set_sess_pinned(nx, latest, sid, false) then return end
					sync_sidebar(nx)
				end
				refresh_omp(nx)
				return
			end
			local latest = load_registry(nx)
			if not latest then return end
			local checked, project = resolve(nx, latest)
			if not checked or not project then return end
			if verb == "resume-omp" then
				split_in_project(nx, project, omp_command(project.cwd, checked.file))
				return
			end
			if not set_sess_pinned(nx, latest, sid, verb == "pin-sess") then return end
			sync_sidebar(nx)
		end)
		if not started then reject(now, tostring(err)) end
	end

	if verb == "resume-omp" or verb == "pin-sess" or verb == "unpin-sess" then run(cx, reg, nil); return end
	local session = resolve(cx, reg)
	if not session then return end
	if verb == "rename-sess" then
		cx:prompt({ value = session.title, placeholder = "Conversation title", icon = "pen", action = "Rename" }):next(function(value, _err, nx)
			if not value or not nx then return end
			local title = clean_name(value:gsub("%s+", " "))
			if title == "" then reject(nx, "Enter a non-empty conversation title.")
			elseif title ~= session.title then
				with_history(nx, function(now, latest) run(now, latest, title) end)
			end
		end)
	else
		cx:pick({
			placeholder = 'Delete "' .. session.title .. '"?', icon = "trash", action = "Choose",
			items = {
				{ id = "cancel", label = "Cancel", icon = "x" },
				{ id = "confirm", label = "Delete permanently", detail = sid .. " · " .. session.title, icon = "trash" },
			},
		}):next(function(choice, _err, nx)
			if choice and choice.id == "confirm" and nx then
				with_history(nx, function(now, latest) run(now, latest, nil) end)
			end
		end)
	end
end

-- A menu may outlive its row. Never open or recreate a session to resolve a stale block.
local function resolve_block(cx: WindowCx, reg: Registry, target: string): (number?, ManagedSession?)
	local pid, host, sid, tid, id = target:match("^([^:]+):(%d+):(%d+):(%d+):(%d+)$")
	local project = pid and find_project_by_id(reg, pid)
	if not project or project.host ~= tonumber(host) or project.session_id ~= tonumber(sid) then return nil, nil end
	local pane, tab_id = tonumber(id), tonumber(tid)
	if not pane or cx.session:tab_of(pane) ~= tab_id then return nil, nil end
	for _, tab in cx.session:tabs() do
		if tab.id == tab_id and tab.session == project.session_id then
			for _, session in cx.sessions:list() do
				if session.id == tab.session and session.host == project.host then return pane, session end
			end
			break
		end
	end
	return nil, nil
end

dispatch = function(ev, cx)
	if ev.ev == "scroll" then
		if viewport.filter == "" then viewport.top = tonumber(ev.value)
		else viewport.filtered_top = tonumber(ev.value) end
		return true
	elseif ev.ev == "filter" then
		viewport.filter, viewport.filtered_top = ev.value, 0
		return true
	end
	local cmd = ev.value

	if cmd == "hide-sidebar" then
		hide_sidebar(cx)
		return true
	elseif cmd == "refresh-all" then
		last_read_error = nil
		refresh_omp(cx)
		sync_sidebar(cx)
		return true
	elseif cmd == "add-project" then
		open_add_picker(cx, nil)
		return true
	end

	local verb, rest = cmd:match("^([^=]+)=(.+)$")
	if not verb or not rest then return false end
	local reg = load_registry(cx)
	if not reg then return true end

	if verb == "toggle" then
		local p = find_project_by_id(reg, rest)
		if p then
			p.expanded = not (p.expanded ~= false)
			if save_registry(cx, reg) then sync_sidebar(cx) end
		end
		return true
	elseif verb == "open" then
		open_project(cx, find_project_by_id(reg, rest))
		return true
	elseif verb == "launch" then
		local target, pid, block = rest:match("^(([^:]+):[^:]+:[^:]+):(.+)$")
		if not reconcile(cx, reg, cx.sessions:list()) then return true end
		local p = pid and find_project_by_id(reg, pid)
		if not p or launch_target(p) ~= target then
			cx:toast("error", "Project changed", "Reopen the project menu to choose a destination.")
			sync_sidebar(cx)
		elseif block == "new_shell_block" then
			split_in_project(cx, p, nil)
		elseif block == "new_agent_block" then
			split_in_project(cx, p, omp_command(p.cwd, nil))
		else
			for _, item in LAUNCH_MENU do
				if item.id == block then
					run_builtin_in_project(cx, p, item.id)
					break
				end
			end
		end
		return true
	elseif verb == "rename" then
		local p = find_project_by_id(reg, rest)
		if p then
			cx:prompt({ value = p.name, placeholder = "Project name", action = "Rename" }):next(function(new_val, _err, nx2)
				if new_val and nx2 then
					local r2 = load_registry(nx2)
					if not r2 then return end
					local p2 = find_project_by_id(r2, p.id)
					if p2 then
						local name = project_name(nx2, r2, new_val, p2)
						if not name or name == p2.name then return end
						p2.name = name
						if save_registry(nx2, r2) then sync_sidebar(nx2) end
					end
				end
			end)
		end
		return true
	elseif verb == "close-sess" then
		local pid, host, sid = rest:match("^(.+):(%d+):(%d+)$")
		local sessions = cx.sessions:list()
		if not reconcile(cx, reg, sessions) then return true end
		local target = pid and witnessed[pid]
		if not target or target.id ~= tonumber(sid) or target.host ~= tonumber(host) or not can_close(sessions, target) then
			cx:toast("error", "Session no longer available", "Refresh Projects and select the session again.")
		elseif target.locked then
			cx:toast("error", "Session locked", "Unlock the session in Tern before closing it.")
		else
			local ok, err = pcall(function() cx.sessions:close(target.id) end)
			if not ok then cx:toast("error", "Cannot close session", tostring(err)) end
		end
		sync_sidebar(cx)
		return true
	elseif verb == "del-proj" then
		for i, item in reg.projects do
			if item.id == rest then
				table.remove(reg.projects, i)
				if not save_registry(cx, reg) then return true end
				break
			end
		end
		sync_sidebar(cx)
		return true
	elseif verb == "focus-block" or verb == "close-block" then
		local pane, session = resolve_block(cx, reg, rest)
		if pane and session then
			local ok, err = pcall(function()
				if verb == "close-block" then
					cx.layout:close(pane)
				else
					if not session.current then cx.sessions:switch(session.id) end
					cx.layout:focus(pane)
				end
			end)
			if not ok then cx:toast("error", "Block action failed", tostring(err)) end
		else
			cx:toast("warning", "Block no longer available", "Choose a block from the updated project tree.")
		end
		sync_sidebar(cx)
		return true
	elseif verb == "hist-more" then
		history_limits[rest] = (history_limits[rest] or MAX_HISTORY_TREE) + MAX_HISTORY_TREE
		sync_sidebar(cx)
		return true
	elseif verb == "hist-less" then
		history_limits[rest] = nil
		sync_sidebar(cx)
		return true
	elseif history_actions[verb] then
		with_history(cx, function(nx, latest) manage_history(nx, latest, verb, rest) end)
		return true
	end

	return false
end

-- Native Files Drawer Header Buttons (quick pin folder + toggle Projects tree)
tern.files.button({
	id = "toggle-projects",
	title = if tern.runtime.os == "macos" then "Toggle Projects (Cmd+Alt+B)" else "Toggle Projects (Ctrl+Alt+B)",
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
			for _, host in cx.hosts:list() do
				if host.name == files.host then
					register_folder(cx, files.root, host.id)
					return
				end
			end
			cx:toast("error", "Project host unavailable", files.host)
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
		local project = nil
		if root == "" then
			local current, ok = active_project(cx)
			if not ok then return end
			project = current
		else
			local reg = load_registry(cx)
			if not reg then return end
			project = find_project_by_key(reg, root)
			local host = desktop_host(cx)
			if not host or host.name ~= files.host or (project and not local_history(project, host)) then project = nil end
		end
		if project then open_omp_history_picker(cx, project)
		else cx:toast("info", "Add this folder as a project first", files.root or "") end
	end,
})

tern.chrome.window_title(function(win: WindowInfo): string?
	local p = nil
	for _, project in cached_registry.projects do
		local session = witnessed[project.id]
		-- Tern changes win.space immediately on a native rename, without a
		-- session-renamed event. The focused pane still identifies this session.
		if session and session.current and win.pane == cached_focused_pane then
			p = project
			break
		end
	end
	if not p then return nil end
	if win.tab and win.tab ~= "" then
		return "[" .. p.name .. "] — " .. tostring(win.tab)
	end
	return "[" .. p.name .. "]"
end)

-- Lifecycle Events
-- Reload replaces the VM, not the sessions. Hand off only bindings this
-- window verified; unload does not run when the window or daemon closes.
local loaded_at = tern.now()
local function reload_key(cx: WindowCx): string
	return "bindings:reload:" .. cx:window_key()
end

tern.on("unload", function(cx: WindowCx)
	if not next(witnessed) then return end
	local identities = {}
	for id, session in witnessed do
		identities[id] = { host = session.host, id = session.id }
	end
	write_storage(cx, reload_key(cx), { at = tern.now(), sessions = identities })
end)

local function take_bindings(cx: WindowCx, fresh: boolean)
	local key = reload_key(cx)
	local ok, handoff = pcall(tern.kv.get, key)
	if not ok or handoff == nil then return end
	-- A disabled plugin can leave an unconsumed handoff. Never import it
	-- into a fresh window or across a reset of Tern's process-local clock.
	if not write_storage(cx, key, nil) or fresh then return end
	if type(handoff) == "table" and type(handoff.at) == "number" and handoff.at <= loaded_at
		and type(handoff.sessions) == "table" then
		reloaded = handoff.sessions
	end
end

local started = false
local function start(cx: WindowCx, fresh: boolean)
	if started then return end
	started = true
	take_bindings(cx, fresh)
	refresh_omp(cx)
	sync_sidebar(cx)
end
tern.on("window_start", function(cx) start(cx, true) end)
tern.timer(0, function(cx) if cx then start(cx, false) end end)

tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	working_since[ev.pane] = nil
	refresh_omp(cx)
	if ev.result == "closed" then
		pane_outcomes[ev.pane] = nil
	elseif ev.result == "failed" or ev.result == "done" then
		pane_outcomes[ev.pane] = { state = ev.result, unseen = ev.pane ~= cx.session:focused() }
	elseif ev.result == "exited" and not pane_outcomes[ev.pane] then
		local p = cx.session:pane(ev.pane)
		local failed = p ~= nil and ((p.exited ~= nil and p.exited ~= 0) or (p.error ~= nil and p.error ~= ""))
		pane_outcomes[ev.pane] = {
			state = if failed then "failed" else "done",
			unseen = (ev.pane ~= cx.session:focused()),
		}
	end
	schedule_sync(cx)
end)

tern.on("agent_state", function(ev: AgentStateEvent, cx: WindowCx)
	if mounted and ev.new == "idle" and not current_files[ev.pane] then observe_omp(cx) end
	if ev.new == "working" or ev.new == "waiting_input" then
		pane_outcomes[ev.pane] = nil
	end
	working_since[ev.pane] = if ev.new == "working" then tern.now() else nil
	schedule_sync(cx)
end)

tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	-- Also capture brief visits between coalesced snapshots.
	mark_result_seen(ev.pane)
	schedule_sync(cx)
end)

tern.on("pane_closed", function(ev: any, cx: WindowCx)
	refresh_omp(cx)
	if type(ev) == "table" and type(ev.pane) == "number" then
		pane_outcomes[ev.pane] = nil
		working_since[ev.pane] = nil
	end
	schedule_sync(cx)
end)

tern.on("session_ended", function(ev, cx)
	initial_roots[ev.session] = nil
	for id, previous in startup do
		if previous.id == ev.session then startup[id] = nil end
	end
	for id, session in witnessed do
		if session.id == ev.session then witnessed[id] = nil end
	end
	schedule_sync(cx)
end)

for _, ev_name in { "tab_created", "tab_closed", "pane_created", "title", "cwd", "command_started", "command_finished" } do
	tern.on(ev_name, function(ev, cx)
		if mounted and ev_name == "title" and ev.pane then
			local pane = cx.session:pane(ev.pane)
			if pane and pane.kind == "agent" then observe_omp(cx) end
		end
		schedule_sync(cx)
	end)
end

-- Override errors fall through to Tern, which can start work in the wrong directory.
local function root_command(id: string, placement: Placement)
	tern.override(id, function(cx)
		local ok, handled = pcall(function()
			local project, available = active_project(cx)
			if not available then return true end
			if not project then return false end
			local command = if id == "new_agent_block" then omp_command(project.cwd, nil) else nil
			split_in_project(cx, project, command, placement)
			return true
		end)
		if ok then return handled end
		cx:toast("error", "Project launch failed", tostring(handled))
		return true
	end)
end

root_command("new_tab", "tab")
root_command("new_shell_block", "right")
root_command("new_agent_block", "right")
root_command("split_right", "right")
root_command("split_down", "down")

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
		local p, ok = active_project(cx)
		if not ok then return end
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
		local reg = load_registry(cx)
		if not reg then return end
		for _, p in reg.projects do
			table.insert(items, { id = p.id, label = p.name, detail = p.cwd })
		end
		if #items == 0 then open_add_picker(cx, nil); return end
		cx:pick({ items = items, placeholder = "Switch project" }):next(function(choice, _, nx)
			if not choice or not nx then return end
			local latest = load_registry(nx)
			if latest then open_project(nx, find_project_by_id(latest, choice.id)) end
		end)
	end,
})
