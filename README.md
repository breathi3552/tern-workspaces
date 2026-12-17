# tern-workspaces

Projects uses Tern's window sidebar to switch between project folders and their native sessions. It leaves every content pane available for work. Tested on [Tern](https://tern.build) 0.9.58 for Windows.

## Features

- **Persistent Workspaces**: Projects reconnect to restored Tern sessions after restart. Opening a dormant project recreates its session only when the name is free. A conflicting session stays untouched; rename the project or the session to resolve the conflict.
- **Unique Project Names**: Adding or renaming a project ignores surrounding whitespace and letter case when checking for duplicates. To add another folder with the same name, rename the existing project first. Older duplicate names are disambiguated without removing folders or closing sessions.
- **Unified Tree View**: Expand projects to see live tabs (status badges, elapsed time, and block types) alongside local `omp` session history. Select **Filter projects** to search by name or path. Press `Esc` or select **Clear filter** to return to your previous position. Each window keeps its filter and scroll position when you hide and reopen Projects.
- **Quick Row Actions**: Click a project to open or switch to its session. Use its `+` menu or right-click the project to launch Agent, Terminal, Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, or Git. Git, Notebook, and Board use the project root even if the shell has changed directories.
- **Root-Locked Commands**: In a project's session, `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` start new panes in the project root.
- **OMP History Management**: Pin, rename, delete, or one-click resume `omp` sessions (`omp --resume <id>`) directly from the sidebar.

## Installation

Until the global sidebar is merged, `tern plugin install github.com/breathi3552/tern-workspaces` installs the older version from `main`. To try the sidebar, check out `integration/global-sidebar` and link the plugin from the repository root:

```sh
git clone --branch integration/global-sidebar https://github.com/breathi3552/tern-workspaces.git
cd tern-workspaces
tern plugin link .
```

If you already have that branch checked out, run only `tern plugin link .` from the directory containing `plugin.toml`. Tern loads the plugin in place, so keep the checkout on that branch.

OMP history requires Node.js on the host. The Windows native folder dialog uses `pwsh`; when connected remotely, use manual path entry instead.

## Showing and hiding Projects

On first install, Projects replaces the tab list and filter in a visible side tab bar. Select **Hide Projects** (×) to get the list and filter back, including tabs in sessions with no project. Hiding the tree leaves your work open. Each window remembers its choice across tab and session switches, plugin reloads and restarts.

Use any of these to toggle the tree:

- Run **Project Spaces: Toggle Projects View** in the command palette.
- Open **Files**, hover over the drawer and click the **Toggle Projects** folder button in its header. The adjacent buttons add the Files root as a project or open its OMP history.
- Press `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS).

Startup and refresh leave top tabs and auto-hide alone. If the sidebar is offscreen, the first toggle switches to side tabs and turns off auto-hide as needed. Hiding Projects then restores the native side tab list. Use Tern’s **Toggle tab orientation** or **Show/hide sidebar** to change the layout again. There is no Projects widget to install or configure.

## Tests

Run `npm test` for the isolated transcript checks. Run `npm run e2e` from an interactive Windows desktop with Node.js 24+ (including `RegExp.escape`), npm, Tern 0.9.58 (`tern.exe`), OMP 19.6 (`omp`) and PowerShell 7 (`pwsh.exe`) on PATH. No npm dependencies are needed. The command runs all `tests/e2e/*.test.mjs` scenarios serially against the plugin in this checkout.

Each scenario opens real windows using temporary projects, an isolated home for OMP, a private configuration and a separate Tern daemon. Do not interact with the test windows. On failure, the console prints the temporary evidence directory for screenshots and window state. A missing desktop or executable is an unverified run, not a pass.

## Shortcuts

- `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS): Toggle Projects
- `Ctrl+Alt+A` (`Cmd+Alt+A` on macOS): Add project folder
- `Ctrl+Alt+H` (`Cmd+Alt+H` on macOS): Resume `omp` history picker
- `Ctrl+Alt+P` (`Cmd+Alt+P` on macOS): Switch project

## License

MIT
