# tern-workspaces

Projects uses Tern's window sidebar to switch between project folders and their native sessions. It leaves every content pane available for work. Tested on [Tern](https://tern.build) 0.9.58 for Windows.

## Installation

Install the plugin from GitHub:

```sh
tern plugin install github.com/breathi3552/tern-workspaces
```

To work on the plugin locally, run `tern plugin link .` **instead** from the checkout containing `plugin.toml`. Tern loads the files in place, so keep that checkout available.

OMP history requires Node.js on the desktop and `omp` on PATH to resume conversations. The Windows folder picker requires `pwsh` and always browses the desktop host. To add a folder on a remote host, enter its path manually while connected to that host.

## Getting started

Run **Project Spaces: Add Project…** from the command palette and choose a folder. Click its name in Projects to open or switch to its Tern session. Removing the project from the tree does not close the session or delete the folder.

- **Persistent Workspaces**: Projects reconnect to restored Tern sessions after restart. Opening a dormant project recreates its session only when the name is free. A conflicting session stays untouched; rename the project or the session to resolve the conflict.
- **Unique Project Names**: Adding or renaming a project ignores surrounding whitespace and letter case when checking for duplicates. To add another folder with the same name, rename the existing project first. Older duplicate names are disambiguated without removing folders or closing sessions.
- **Unified Tree View**: Expand projects to see live tabs (status badges, elapsed time, and block types) alongside local `omp` session history. Select **Filter projects** to search by name or path. Press `Esc` or select **Clear filter** to return to your previous position. Each window keeps its filter and scroll position when you hide and reopen Projects.
- **Quick Row Actions**: Use a project's `+` menu or right-click the project to launch Agent, Terminal, Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, or Git. Git, Notebook, and Board use the project root even if the shell has changed directories.
- **Root-Locked Commands**: In a project's session, `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` start new panes in the project root.
- **OMP History**: Select a conversation to resume it in a new pane using its local transcript file. You can also pin or rename conversations. **Delete permanently** removes the transcript from disk. If a conversation has changed since the last scan, refresh history and select it again.

## Showing and hiding Projects

On first install, Projects replaces the tab list and filter in a visible side tab bar. Select **Hide Projects** (×) to get the list and filter back, including tabs in sessions with no project. Hiding the tree leaves your work open. Each window remembers its choice across tab and session switches, plugin reloads and restarts.

Use any of these to toggle the tree:

- Run **Project Spaces: Toggle Projects View** in the command palette.
- Open **Files**, hover over the drawer and click the **Toggle Projects** folder button in its header. The adjacent buttons add the Files root as a project or open its OMP history.
- Use the toggle shortcut listed below.

Startup and refresh leave top tabs and auto-hide alone. If the sidebar is offscreen, the first toggle switches to side tabs and turns off auto-hide as needed. Hiding Projects then restores the native side tab list. Use Tern’s **Toggle tab orientation** or **Show/hide sidebar** to change the layout again. There is no Projects widget to install or configure.

## Shortcuts

- `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS): Toggle Projects
- `Ctrl+Alt+A` (`Cmd+Alt+A` on macOS): Add project folder
- `Ctrl+Alt+H` (`Cmd+Alt+H` on macOS): Open OMP history for the current project, or add a project if none is active
- `Ctrl+Alt+P` (`Cmd+Alt+P` on macOS): Switch project

## Tests

- `npm test`: isolated transcript checks.
- `npm run test:native`: Tern 1.0.2+ and Node.js on PATH, no interactive desktop needed. Tern runs `tests/*.txt` against this plugin in an isolated headless window, in light and dark themes. These scenarios own first-install/single-pane, same-title block navigation with Canvas preservation, and top-tabs reveal/hide coverage. Use `npm run test:native -- --out /path/outside/checkout` to keep screenshots and layout evidence; keep output outside a linked plugin directory.
- Run `npm run e2e` from an interactive Windows desktop with Node.js 24+ (including `RegExp.escape`), npm, Tern 0.9.58 (`tern.exe`), OMP 19.6 (`omp`) and PowerShell 7 (`pwsh.exe`) on PATH. The command runs all `tests/e2e/*.test.mjs` scenarios serially against the plugin in this checkout.

No npm dependencies are needed. The remaining Windows scenarios keep real OS folder picking, accessibility, daemon/restart, OMP history, and other behaviors not replaced by the native scenarios. Each opens real windows using temporary projects, an isolated home for OMP, a private configuration and a separate Tern daemon. Do not interact with the test windows. On failure, the console prints the temporary evidence directory for screenshots and window state. A missing desktop or executable is an unverified run, not a pass.

## License

MIT
