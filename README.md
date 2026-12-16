# tern-workspaces

Projects uses Tern's window sidebar to switch between project folders and their native sessions. It leaves every content pane available for work. Tested on [Tern](https://tern.build) 0.9.58 for Windows.

## Features

- **Persistent Workspaces**: Keep projects in the sidebar even after closing all tabs or ending a Tern session; clicking a dormant project or its history automatically recreates the session.
- **Unified Tree View**: Expandable projects showing live tabs (status badges, elapsed time, and block types) alongside local `omp` session history.
- **Quick Row Actions**: Click a project to switch/open its session; use right-side `+` menu to launch Agent, Terminal, or any Tern native block (Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, Git) directly in that project.
- **Root-Locked Commands**: Overrides `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` so new panes always start in the project root.
- **OMP History Management**: Pin, rename, delete, or one-click resume `omp` sessions (`omp --resume <id>`) directly from the sidebar.
- **Navigation**: Use **Project Spaces: Toggle Projects View** in the command palette or the folder button in the Files header to switch between Projects and Tern's native tab list. Files also offers Add and History. No status bar widget is required.

## Installation

```sh
tern plugin install github.com/breathi3552/tern-workspaces
```

For local development:

```sh
tern plugin link /path/to/tern-workspaces
```

OMP history requires Node.js on the host. The Windows native folder dialog uses `pwsh`; when connected remotely, use manual path entry instead.

## Tests

Run `npm test` for the isolated transcript checks. Run `npm run e2e` from an interactive Windows desktop with Node.js 24+, npm and Tern 0.9.58 (`tern.exe` and `tern` on PATH). No npm dependencies are needed. The command runs all `tests/e2e/*.test.mjs` scenarios serially against the plugin in this checkout.

Each scenario opens real windows using temporary projects, an isolated home for OMP, a private configuration and a separate Tern daemon. Do not interact with the test windows. On failure, the console prints the temporary evidence directory for screenshots and window state. A missing desktop or executable is an unverified run, not a pass.

## Shortcuts

- `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS): Toggle Workspaces sidebar
- `Ctrl+Alt+A` (`Cmd+Alt+A` on macOS): Add project folder
- `Ctrl+Alt+H` (`Cmd+Alt+H` on macOS): Resume `omp` history picker
- `Ctrl+Alt+P` (`Cmd+Alt+P` on macOS): Switch project

## License

MIT
