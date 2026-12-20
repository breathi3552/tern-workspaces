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

local function new_items(space, launches, items)
	local prefix = "launch=" .. space.launch_target .. ":"
	items = items or {}
	for _, launch in launches do
		if launch.separator then table.insert(items, "-") end
		table.insert(items, { id = prefix .. launch.id, label = launch.label })
	end
	return items
end

local function project_space_menu(space, launches)
	local id = space.id
	local items = {
		{ id = "open-space=" .. id, label = space.has_binding and "Switch to project space" or "Open project space" },
		{ id = "rename=" .. id, label = "Rename project" },
	}
	if space.close_session_target then
		table.insert(items, { id = "close-tern-session=" .. space.close_session_target, label = "Close Tern Session", destructive = true })
	end
	table.insert(items, { id = "remove-project=" .. id, label = "Remove from Projects", destructive = true })
	table.insert(items, "-")
	return new_items(space, launches, items)
end

local function block_row(ui, group, space, block)
	local target = space.id .. ":" .. block.id
	local focus = "focus-block=" .. target
	local status = block.status
	local state = ({ waiting = "Waiting", working = "Running", done = "Done", failed = "Failed" })[status.kind]
	local detail = state or ""
	if status.text ~= "" then detail ..= " " .. status.text end
	if status.unseen then detail ..= " · Unread" end
	local focused = space.current and block.focused
	local label = block.label .. " · " .. block.location .. (detail ~= "" and (" · " .. detail) or "")
	if focused then label ..= " · Focused" end
	local button = kit.el(group, "block-" .. block.id, "button", {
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
	kit.el(button, "icon", "span", { icon = block.icon })
	local content = kit.el(button, "block", "span", { class = "block" })
	kit.el(content, "label", "span", { class = "label", text = block.label })
	kit.el(content, "location", "span", { class = "location", text = block.location })
	if detail ~= "" then kit.el(button, "status", "span", { class = "detail", text = detail }) end
end

local function conversation_row(ui, group, space, conversation)
	local id = conversation.id
	local target = space.id .. ":" .. id .. ":" .. conversation.revision
	local resume = "resume-omp=" .. target
	local label = conversation.title .. " · " .. id
	local button = kit.el(group, "history-" .. id, "button", {
		class = conversation.pinned and "leaf pinned" or "leaf history",
		title = label, ["aria-label"] = conversation.duplicate and label or conversation.title,
		on = {
			click = action(ui, resume),
			contextmenu = menu(ui, function()
				return {
					{ id = resume, label = "Resume" },
					{ id = (conversation.pinned and "unpin-omp=" or "pin-omp=") .. target, label = conversation.pinned and "Unpin" or "Pin" },
					{ id = "rename-omp=" .. target, label = "Rename" },
					"-",
					{ id = "delete-omp=" .. target, label = "Delete conversation…", destructive = true },
				}
			end, group.key),
		},
	})
	kit.el(button, "icon", "span", { icon = conversation.pinned and "pin" or "history" })
	kit.el(button, "title", "span", { class = "label", text = conversation.title })
	local detail = if conversation.duplicate then id:sub(-8) else conversation.when
	kit.el(button, "time", "span", { class = "detail", text = detail })
end

local function project_space_row(ui, rows, space, launches)
	local group = kit.el(rows, space.id, "div", { class = "group" })
	local row = kit.el(group, "row", "div", { class = space.current and "project-space current" or "project-space" })
	local fold = space.expanded and "Collapse " or "Expand "
	tool(row, "fold", fold .. space.name, space.expanded and "chev" or "chev-r", action(ui, "toggle=" .. space.id))
	kit.el(row, "open", "button", {
		class = "name", text = space.name, title = space.root,
		["aria-label"] = space.current and ("Current project: " .. space.name) or space.name,
		on = {
			click = action(ui, "open-space=" .. space.id),
			contextmenu = menu(ui, function() return project_space_menu(space, launches) end),
		},
	})
	if space.counts then
		local summary = kit.el(group, "summary", "div", { class = "summary" })
		for _, kind in { "failed", "waiting", "working", "done", "unread" } do
			local count = space.counts[kind]
			if count then
				local label = if kind == "working" then "running" else kind
				kit.el(summary, kind, "span", { class = kind, text = count .. " " .. label })
			end
		end
	end
	tool(row, "new", "New in " .. space.name, "plus", menu(ui, function() return new_items(space, launches) end))
	if not space.expanded then return end
	for _, block in space.blocks do block_row(ui, group, space, block) end
	local history = space.omp_history
	if #history.rows > 0 then
		kit.el(group, "heading", "div", { class = "heading", text = "OMP history" })
		for _, conversation in history.rows do conversation_row(ui, group, space, conversation) end
	elseif #space.blocks == 0 then
		kit.el(group, "start", "div", { class = "heading", text = "Use + to start work" })
	end
	if history.remaining > 0 or history.paged then
		local controls = kit.el(group, "pages", "div", { class = "pages" })
		if history.remaining > 0 then
			kit.el(controls, "more", "button", {
				text = "More (" .. history.remaining .. ")", on = { click = action(ui, "hist-more=" .. space.id) },
			})
		end
		if history.paged then
			kit.el(controls, "less", "button", { text = "Collapse", on = { click = action(ui, "hist-less=" .. space.id) } })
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
		local panel = kit.el(root, "projects", "div", { class = "project-tree" })
		local head = kit.el(panel, "header", "div", { class = "head" })
		kit.el(head, "title", "span", { class = "name", text = "Projects" })
		if #model.project_spaces > 0 then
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
		if #model.project_spaces == 0 then
			kit.el(rows, "empty", "div", { class = "empty", text = "No projects yet" })
			kit.el(rows, "add", "button", {
				class = "add", text = "Add a project folder", on = { click = action(ui, "add-project") },
			})
		end
		local query = filter and filter:lower() or ""
		local matched = false
		for _, space in model.project_spaces do
			if query == "" or space.name:lower():find(query, 1, true) or space.root:lower():find(query, 1, true) then
				project_space_row(ui, rows, space, model.launches)
				matched = true
			end
		end
		if not matched and #model.project_spaces > 0 then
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
