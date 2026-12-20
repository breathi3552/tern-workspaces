-- A service-less pane supplies cwd to native commands without starting a shell.
return {
	mount = function(ui)
		ui.el("launch", "", "p")
		ui.text("launch", "Opening block in project space…")
	end,
}
