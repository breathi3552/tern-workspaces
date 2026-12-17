local kit = tern.kit
local view = kit.view()

local function action(ui, command)
	return function() ui.send("projects", "action", command) end
end

local function tool(parent, key, label, icon, click)
	kit.el(parent, key, "button", {
		class = "tool", title = label, ["aria-label"] = label, icon = icon,
		on = { click = click },
	})
end

local function menu(ui, items, anchor)
	return function(_, ev)
		ui.menu(anchor or ev.key, items(), { x = ev.clientX, y = ev.clientY })
	end
end

local function new_items(project, launches, items)
	local prefix = "launch=" .. project.launch_target .. ":"
	items = items or {}
	for _, launch in launches do
		if launch.separator then table.insert(items, "-") end
		table.insert(items, { id = prefix .. launch.id, label = launch.label })
	end
	return items
end

local function project_menu(project, launches)
	local id = project.id
	local items = {
		{ id = "open=" .. id, label = project.live and "Switch" or "Open" },
		{ id = "rename=" .. id, label = "Rename" },
	}
	if project.close_target then
		table.insert(items, { id = "close-sess=" .. project.close_target, label = "Close session", destructive = true })
	end
	table.insert(items, { id = "del-proj=" .. id, label = "Remove", destructive = true })
	table.insert(items, "-")
	return new_items(project, launches, items)
end

local function pane_row(ui, group, project, pane)
	local target = project.id .. ":" .. pane.id
	local focus = "focus-block=" .. target
	local status = pane.status
	local state = ({ waiting = "Waiting", working = "Running", done = "Done", failed = "Failed" })[status.kind]
	local detail = state or ""
	if status.text ~= "" then detail ..= " " .. status.text end
	if status.unseen then detail ..= " · Unread" end
	local focused = project.current and pane.focused
	local label = pane.label .. " · " .. pane.location .. (detail ~= "" and (" · " .. detail) or "")
	if focused then label ..= " · Focused" end
	local button = kit.el(group, "pane-" .. pane.id, "button", {
		class = "leaf " .. status.kind .. (focused and " active" or ""),
		title = label, ["aria-label"] = label,
		on = {
			click = action(ui, focus),
			-- Keep the menu anchored if a refresh removes the target while it is open.
			contextmenu = menu(ui, function()
				return {
					{ id = focus, label = "Focus" },
					{ id = "close-block=" .. target, label = "Close", destructive = true },
				}
			end, group.key),
		},
	})
	kit.el(button, "icon", "span", { icon = pane.icon })
	local block = kit.el(button, "block", "span", { class = "block" })
	kit.el(block, "label", "span", { class = "label", text = pane.label })
	kit.el(block, "location", "span", { class = "location", text = pane.location })
	if detail ~= "" then kit.el(button, "status", "span", { class = "detail", text = detail }) end
end

local function history_row(ui, group, project, session)
	local id = session.id
	local target = project.id .. ":" .. id .. ":" .. session.revision
	local resume = "resume-omp=" .. target
	local label = session.title .. " · " .. id
	local button = kit.el(group, "history-" .. id, "button", {
		class = session.pinned and "leaf pinned" or "leaf history",
		title = label, ["aria-label"] = session.duplicate and label or session.title,
		on = {
			click = action(ui, resume),
			contextmenu = menu(ui, function()
				return {
					{ id = resume, label = "Resume" },
					{ id = (session.pinned and "unpin-sess=" or "pin-sess=") .. target, label = session.pinned and "Unpin" or "Pin" },
					{ id = "rename-sess=" .. target, label = "Rename" },
					"-",
					{ id = "del-sess=" .. target, label = "Delete", destructive = true },
				}
			end, group.key),
		},
	})
	kit.el(button, "icon", "span", { icon = session.pinned and "pin" or "history" })
	kit.el(button, "title", "span", { class = "label", text = session.title })
	local detail = if session.duplicate then id:sub(-8) else session.when
	kit.el(button, "time", "span", { class = "detail", text = detail })
end

local function project_row(ui, rows, project, launches)
	local group = kit.el(rows, project.id, "div", { class = "group" })
	local row = kit.el(group, "row", "div", { class = project.current and "project current" or "project" })
	local fold = project.expanded and "Collapse " or "Expand "
	tool(row, "fold", fold .. project.name, project.expanded and "chev" or "chev-r", action(ui, "toggle=" .. project.id))
	kit.el(row, "open", "button", {
		class = "name", text = project.name, title = project.cwd,
		["aria-label"] = project.current and ("Current project: " .. project.name) or project.name,
		on = {
			click = action(ui, "open=" .. project.id),
			contextmenu = menu(ui, function() return project_menu(project, launches) end),
		},
	})
	if project.counts then
		local summary = kit.el(group, "summary", "div", { class = "summary" })
		for _, kind in { "failed", "waiting", "working", "done", "unread" } do
			local count = project.counts[kind]
			if count then
				local label = if kind == "working" then "running" else kind
				kit.el(summary, kind, "span", { class = kind, text = count .. " " .. label })
			end
		end
	end
	tool(row, "new", "New in " .. project.name, "plus", menu(ui, function() return new_items(project, launches) end))
	if not project.expanded then return end
	for _, pane in project.panes do pane_row(ui, group, project, pane) end
	local history = project.history
	if #history.rows > 0 then
		kit.el(group, "heading", "div", { class = "heading", text = "OMP history" })
		for _, session in history.rows do history_row(ui, group, project, session) end
	elseif #project.panes == 0 then
		kit.el(group, "start", "div", { class = "heading", text = "Use + to start work" })
	end
	if history.remaining > 0 or history.paged then
		local controls = kit.el(group, "pages", "div", { class = "pages" })
		if history.remaining > 0 then
			kit.el(controls, "more", "button", {
				text = "More (" .. history.remaining .. ")", on = { click = action(ui, "hist-more=" .. project.id) },
			})
		end
		if history.paged then
			kit.el(controls, "less", "button", { text = "Collapse", on = { click = action(ui, "hist-less=" .. project.id) } })
		end
	end
end

local filter, unfiltered_top = nil, 0

local function remember_scroll(ui, ev)
	if not filter or filter == "" then unfiltered_top = ev.scrollTop end
	ui.send("projects", "scroll", tostring(ev.scrollTop))
end

local function render(ui, model, top, focus_filter)
	local field, rows
	local function change_filter(value)
		filter = value
		ui.send("projects", "filter", value or "")
		render(ui, model, if value and value ~= "" then 0 else unfiltered_top)
	end
	view.render(ui, "", nil, function(root)
		local panel = kit.el(root, "projects", "div", { class = "workspace-tree" })
		local head = kit.el(panel, "header", "div", { class = "head" })
		kit.el(head, "title", "span", { class = "name", text = "Projects" })
		if #model.projects > 0 then
			tool(head, "search", "Filter projects", "search", function()
				if filter == nil then filter = "" end
				render(ui, model, nil, true)
			end)
		end
		tool(head, "refresh", "Refresh projects", "refresh", action(ui, "refresh-all"))
		tool(head, "add", "Add project", "folder-plus", action(ui, "add-project"))
		tool(head, "hide", "Hide Projects", "x", action(ui, "hide-sidebar"))
		if filter ~= nil then
			local bar = kit.el(panel, "filter", "div", { class = "filter" })
			field = kit.el(bar, "query", "input", {
				type = "text", value = filter, placeholder = "Filter by name or path", ["aria-label"] = "Filter projects",
				on = {
					input = function(_, ev) change_filter(ev.value) end,
					keydown = function(_, ev) if ev.value == "Escape" then change_filter(nil) end end,
				},
			})
			tool(bar, "clear", "Clear filter", "x", function() change_filter(nil) end)
		end
		rows = kit.el(panel, "rows", "div", { class = "rows", on = { scroll = remember_scroll } })
		if #model.projects == 0 then
			kit.el(rows, "empty", "div", { class = "empty", text = "No projects yet" })
			kit.el(rows, "add", "button", {
				class = "add", text = "Add a project folder", on = { click = action(ui, "add-project") },
			})
		end
		local query = filter and filter:lower() or ""
		local matched = false
		for _, project in model.projects do
			if query == "" or project.name:lower():find(query, 1, true) or project.cwd:lower():find(query, 1, true) then
				project_row(ui, rows, project, model.launches)
				matched = true
			end
		end
		if not matched and #model.projects > 0 then
			kit.el(rows, "empty", "div", { class = "empty", text = "No matching projects" })
		end
	end)
	if top then ui.scroll(rows.key, 0, top) end
	if focus_filter then ui.focus(field.key) end
end

local function mount(ui, model)
	local viewport = model.viewport
	unfiltered_top = viewport.top
	if viewport.filter ~= "" then filter = viewport.filter end
	render(ui, model, if filter then viewport.filtered_top else unfiltered_top)
end

local function event(ui, ev)
	if ev.ev == "menu" then
		if ev.value ~= "" then ui.send(ev.key, "action", ev.value) end
	else
		view.event(ui, ev)
	end
end

return { mount = mount, update = render, event = event }
