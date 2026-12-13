# tern-workspaces

Persistent project workspace sidebar for [Tern](https://tern.build) (`0.9.35+`), binding project folders to Tern native sessions with root-locked tabs/splits/agents and integrated `omp` session history.

## Features

- **Persistent Workspaces**: Keep projects in the sidebar even after closing all tabs or ending a Tern session; clicking a dormant project or its history automatically recreates the session.
- **Unified Tree View**: Expandable projects showing live tabs (status badges, elapsed time, and block types) alongside local `omp` session history.
- **Quick Row Actions**: Click a project to switch/open its session; use right-side `+` menu to launch Agent, Terminal, or any Tern native block (Browser, Note, Database, Notebook, Board, Canvas, Task Manager, Screen, Git) directly in that project.
- **Root-Locked Commands**: Overrides `new_tab`, `new_shell_block`, `new_agent_block`, `split_right`, and `split_down` so new panes always start in the project root.
- **OMP History Management**: Pin, rename, delete, or one-click resume `omp` sessions (`omp --resume <id>`) directly from the sidebar.
- **Status Bar Widget & Files Header Buttons**: Live status summary in the bottom chrome bar and quick `Add` / `History` buttons in the Files panel.

## Installation

```sh
tern plugin install github.com/breathi3552/tern-workspaces
```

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
