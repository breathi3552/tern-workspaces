# tern-workspaces

Persistent project workspace sidebar for [Tern](https://tern.build) (`0.9.35+`), binding project folders to Tern native sessions with root-locked tabs/splits/agents and integrated `omp` session history.

## Features

- **Persistent Workspaces**: Projects reconnect to restored Tern sessions after restart. Opening a dormant project recreates its session only when the name is free. A conflicting session stays untouched; rename the project or the session to resolve the conflict.
- **Unique Project Names**: Adding or renaming a project ignores surrounding whitespace and letter case when checking for duplicates. To add another folder with the same name, rename the existing project first. Older duplicate names are disambiguated without removing folders or closing sessions.
- **Unified Tree View**: Expandable projects showing live tabs (status badges, elapsed time, and block types) alongside local `omp` session history.
- **Quick Row Actions**: Click a project to switch/open its session; use right-side `+` menu to launch Agent, Terminal, or any Tern native block (Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, Git) directly in that project.
- **Root-Locked Commands**: Overrides `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` so new panes always start in the project root.
- **OMP History Management**: Pin, rename, delete, or one-click resume `omp` sessions (`omp --resume <id>`) directly from the sidebar.
- **Status Bar Widget & Files Header Buttons**: Live status summary in the bottom chrome bar and quick `Add` / `History` buttons in the Files panel.

## Installation

```sh
tern plugin install github.com/breathi3552/tern-workspaces
```

On desktop, **Projects** opens on the left by default. Closing the pane keeps it hidden across tabs and restarts. Use `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS) or the folder button in Files to toggle it.

Tern lists **Projects** in the widget gallery but does not add it to the bottom bar automatically. Open **Settings → Appearance → Edit widgets…** or search for **Edit widgets…** in the command palette, then add **Projects**. Click the widget to show or hide the sidebar; hover for project actions.

For local development:

```sh
tern plugin link /path/to/tern-workspaces
```

OMP history requires Node.js on the host. The Windows native folder dialog uses `pwsh`; when connected remotely, use manual path entry instead. Run `npm install` and `npm test` for the Luau host-boundary and isolated transcript checks.

## Shortcuts

- `Ctrl+Alt+B` (`Cmd+Alt+B` on macOS): Toggle Workspaces sidebar
- `Ctrl+Alt+A` (`Cmd+Alt+A` on macOS): Add project folder
- `Ctrl+Alt+H` (`Cmd+Alt+H` on macOS): Resume `omp` history picker
- `Ctrl+Alt+P` (`Cmd+Alt+P` on macOS): Switch project

## License

MIT
