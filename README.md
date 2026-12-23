# Tern Project Space

Use **Projects** in the global sidebar to switch between project spaces without taking up a pane. A **project** is the project itself and its files. Its **project space** brings together the terminals, Agents, other blocks and OMP history you use in Tern. Requires [Tern](https://tern.build) 1.0.2 or newer to identify open OMP conversations.

## Installation

Install **Tern Project Space** (`tern-project-space`) from its GitHub repository:

```sh
tern plugin install github.com/breathi3552/tern-workspaces
```

To work on the plugin locally, run `tern plugin link .` **instead** from the checkout containing `plugin.toml`. Tern loads the files in place, so keep that checkout available.

If you used a previous plugin, disable it before installing this one. Tern Project Space starts with an empty project list and does not import bindings, pins or sidebar preferences. Add your project roots again. This does not delete project files, Tern Sessions or OMP transcripts.

OMP history requires Node.js on the desktop and `omp` on PATH to resume conversations. The Windows folder picker requires `pwsh` and always browses the desktop host. To add a folder on a remote host, enter its path manually while connected to that host.

## Getting started

Run **Tern Project Space: Add Project…** from the command palette and choose the project’s root folder. Click the project name in **Projects** to open its project space or switch back to it.

- **Project bindings**: Tern groups tabs and their contents into a **Tern Session**. A project can be bound to one Tern Session on its host. Only the project bound to the active Tern Session is the **current project**. Changing a terminal’s directory does not change that binding or the project root.
- **Reopening a project space**: After a restart, Projects reconnects to the bound Tern Session if Tern restores it. **Close Tern Session** closes that group of tabs but keeps the project in Projects. Reopening the project space creates a new Tern Session if needed. A matching name alone never establishes a binding. If the name is taken, rename the project or the conflicting Tern Session.
- **Project names**: Names must be unique, ignoring surrounding whitespace and letter case. Use **Rename project** before adding a second folder with the same name. **Remove from Projects** removes the registration and binding without closing work or deleting files.
- **Project tree**: Expand a project to see its open blocks, their tabs, Agent status and local OMP history. Select **Filter projects** to search by name or path. Press `Esc` or select **Clear filter** to return to your previous position. Each window keeps its filter and scroll position when you hide and reopen Projects.
- **New blocks**: Use the `+` menu or right-click a project name to launch Agent, Terminal, Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, or Git. Git, Notebook, and Board use the project root even if the shell has changed directories.
- **Project root**: In a project space, `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` start new panes at the project root.
- **OMP history**: Select a conversation that isn’t already open to resume it in a new pane. You can also pin or rename it. **Delete conversation…** asks for confirmation. **Delete permanently** removes the local transcript from disk. If a conversation has changed since the last scan, refresh Projects and select it again.

## Showing and hiding Projects

On first install, Projects replaces the tab list and filter in a visible side tab bar. Select **Hide Projects** (×) to get the list and filter back, including tabs in unbound Tern Sessions. Hiding the tree leaves your work open. Each window remembers its choice across tab and project space switches, plugin reloads and restarts.

Use any of these to toggle the tree:

- Run **Tern Project Space: Toggle Projects View** in the command palette.
- Open **Files**, hover over the drawer and click the **Toggle Projects** folder button in its header. The adjacent buttons **Add current folder as project** and **Open OMP history** use the Files root.
- Use the toggle shortcut listed below.

Startup and refresh leave top tabs and auto-hide alone. If the sidebar is offscreen, the first toggle switches to side tabs and turns off auto-hide as needed. Hiding Projects then restores the native side tab list. Use Tern’s **Toggle tab orientation** or **Show/hide sidebar** to change the layout again.

## Shortcuts

- `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS): **Toggle Projects View**
- `Ctrl+Alt+A` (`Cmd+Alt+A` on macOS): **Add Project…**
- `Ctrl+Alt+H` (`Cmd+Alt+H` on macOS): **Open OMP History…** for the current project, or add a project if there is no current project
- `Ctrl+Alt+P` (`Cmd+Alt+P` on macOS): **Switch Project Space…**

## Tests

Run these from the checkout root with Tern 1.0.2 and Node.js 24.4+ on PATH. No npm dependencies are needed.

- `npm test` runs `tern plugin test .` with a disposable home and temp directory. Prefer this on Windows: Tern 1.0.2 otherwise shares plugin data across headless runs. Use `npm test -- tests/projects.txt` for a single scenario. Shell commands run in the checkout. The transcript scenario exercises the real scan and management commands on disposable files.
- `npm run e2e` runs the remaining desktop scenarios serially. Use an interactive Windows desktop with `tern.exe`, npm, OMP (`omp`) and PowerShell 7 (`pwsh.exe`) on PATH.

Only the desktop scenarios open real windows, with temporary projects, an isolated home for OMP, a private configuration and a separate Tern daemon. Do not interact with the test windows. On failure, the console prints the temporary evidence directory for screenshots and window state. A missing desktop or executable is an unverified run, not a pass.

## License

MIT
