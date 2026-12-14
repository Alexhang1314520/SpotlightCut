# macos-spotlight-dev-exclude

English | [简体中文](README.md)

A lightweight macOS CLI tool to audit and batch-exclude **code repositories, AI Agent workspaces, and package manager caches** from Spotlight indexing — slashing background `mds_stores` / `corespotlightd` CPU usage and SSD writes while **keeping Alfred, Raycast, and everyday document search intact**.

## Why?

When running multiple AI coding agents (**Claude Code, Codex, Antigravity, DeepSeek Harness, Cursor, Trae, OpenClaw, OpenCode**, etc.), creating Git worktrees, or regenerating `node_modules` / Rust / Python environments, macOS Spotlight continuously re-indexes hundreds of thousands of files—including hidden folders like `~/.rustup`, `~/.npm`, `~/.cargo`, `~/.gemini`, `~/.claude`, `~/.codex`, and `~/.dsh`.

- Excluding your entire home directory `~` breaks local File Search in **Alfred** and **Raycast**.
- Renaming existing folders with `.noindex` breaks absolute paths, IDE workspaces, and MCP/Skills configs.
- `macos-spotlight-dev-exclude` surgically excludes dev caches, hidden agent directories, `~/Library/Application Support` & caches, and detected code repos while preserving your personal folders (`Desktop`, `Documents`, `Downloads`, `Applications`, `Pictures`, etc.).

## Quick Start

```bash
git clone https://github.com/Alexhang1314520/macos-spotlight-dev-exclude.git
cd macos-spotlight-dev-exclude
chmod +x spotlight-dev-exclude

# 1. Audit Spotlight CPU time & top indexed dev/agent folders (no sudo needed)
./spotlight-dev-exclude --audit

# 2. Preview directories that will be excluded (dry run, no changes)
./spotlight-dev-exclude --dry-run

# 3. Backup plist, apply exclusions idempotently, and reload mds
sudo ./spotlight-dev-exclude --apply

# 4. Wait ~15s and verify indexed counts drop to 0
./spotlight-dev-exclude --verify
```

## Key Features

- **Automatic Real-User Detection**: Safely resolves `$SUDO_USER` home directory instead of `/var/root`.
- **Dynamic Hidden Agent & Cache Discovery**: Automatically covers all `~/.*` hidden folders (skipping `.Trash`).
- **Desktop Agent Coverage**: Excludes `~/Library/Application Support`, `Caches`, `Developer`, `pnpm`, `Python`, `Logs` while keeping Apple `Mail`, `Group Containers`, and iCloud `Mobile Documents`.
- **Smart Repo Detection**: Detects code projects (`.git`, `package.json`, `node_modules`, `pyproject.toml`, `go.mod`, `Cargo.toml`, etc.) without touching personal document folders.
- **Safe & Reversible**: Native Python `plistlib` editing (Unicode/space safe, preserves XML/Binary format), automatic timestamped backups, redundant child-path pruning, and one-command `--restore`.

## Full Disk Access Note

If macOS denies access to `/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist`:
1. Open **System Settings → Privacy & Security → Full Disk Access**.
2. Enable your terminal app (Terminal / iTerm2 / Warp / Ghostty).
3. Fully quit (`Cmd + Q`) and reopen the terminal, then re-run `sudo ./spotlight-dev-exclude --apply`.

## Tests

```bash
python3 -m unittest discover -s tests -v
```

## License

[MIT](LICENSE)
