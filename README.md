# macos-spotlight-dev-exclude

[English](README_EN.md) | 简体中文

一键诊断并批量将 **代码仓库、AI Agent 工作区与包管理缓存** 加入 macOS Spotlight 隐私排除列表的轻量命令行工具——大幅降低 `mds_stores` / `corespotlightd` 后台 CPU 与 SSD 写盘开销，同时**完整保留 Alfred、Raycast 与系统日常文档搜索**。

---

## 为什么需要它？

当你在 Mac 上高频使用 **Claude Code、Codex、Antigravity、DeepSeek Harness、Cursor、Trae、OpenClaw、OpenCode** 等多开 AI Agent，或频繁拉取 Git Worktree、安装 `node_modules` / Rust / Python 虚拟环境时，macOS 自带的 Spotlight（`mds` / `mds_stores` / `corespotlightd`）会在后台持续扫描并重建索引：

- `mds_stores` 与 `corespotlightd` 长期吃掉高额 CPU、机身发热、续航骤降；
- 持续高频写入 SSD，并把「系统数据」撑大数十 GB；
- **隐藏目录同样会被索引**：`~/.rustup`、`~/.npm`、`~/.cargo`、`~/.gemini`、`~/.claude`、`~/.codex`、`~/.dsh` 等动辄几十万个文件都在 Spotlight 索引库里；
- **手动添加太繁琐，一刀切又会伤及 Alfred / Raycast**：
  - 如果把整个 `~` 加入隐私，依赖 Spotlight 元数据的 **Alfred / Raycast 本地文件搜索（File Search）** 会搜不到桌面、文稿、下载里的日常文件；
  - 给现有代码目录改名加 `.noindex` 后缀又会破坏所有绝对路径、IDE 历史与 MCP/Skills 配置。

本工具以**无侵入、可回滚、精细化排除**的方式一次性解决上述问题：只屏蔽开发缓存、AI Agent 与代码目录，保留你的日常文件搜索体验。

---

## 核心特性

- **一键体检（`--audit`）**：无需 `sudo`，直接统计 `mds` 进程累计 CPU 耗时，以及各隐藏 Agent 目录、源码目录当前被 Spotlight 索引的文件数。
- **全量覆盖隐藏 CLI Agent & 缓存**：自动扫描 `~/.*`（跳过 `.Trash`），无需手写清单即可覆盖 `.claude`、`.codex`、`.gemini`、`.dsh`、`.opencode`、`.openclaw`、`.cursor`、`.trae`、`.windsurf`、`.rustup`、`.npm`、`.cargo`、`.cache`、`.local` 等所有工具。
- **整目录覆盖桌面 Agent 运行时**：自动排除 `~/Library/Application Support`、`~/Library/Caches`、`~/Library/Developer`、`~/Library/pnpm`、`~/Library/Python`、`~/Library/Logs`（同时保留 `Mail`、`Group Containers`、`Mobile Documents` 等苹果系统服务与 iCloud 索引）。
- **智能识别代码项目，不误伤个人文档**：自动识别 `~` 及 `~/Documents`、`~/Downloads` 下包含 `.git`、`package.json`、`node_modules`、`pyproject.toml`、`go.mod`、`Cargo.toml` 等工程标记或常见 Agent 工作区目录，保留其他日常文件夹供 **Alfred / Raycast / Spotlight** 正常搜索。
- **安全可逆 & 幂等去重**：
  - 使用 Python `plistlib` 原生读写 `/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist`，完美支持中文与空格路径，并自动保持原 plist 格式；
  - 每次写入前自动备份原文件，支持 `--restore` 一键回滚；
  - 多次运行自动去重，并自动精简已被父目录覆盖的冗余子路径；
  - 自动通过 `SUDO_USER` 解析真实用户主目录，避免 `sudo` 下误判为 `/var/root`。

---

## 快速开始

### 1. 克隆项目

```bash
git clone https://github.com/Alexhang1314520/macos-spotlight-dev-exclude.git
cd macos-spotlight-dev-exclude
chmod +x spotlight-dev-exclude
```

（可选）安装到 PATH 方便随时调用：

```bash
sudo ln -sf "$(pwd)/spotlight-dev-exclude" /usr/local/bin/spotlight-dev-exclude
```

### 2. 先诊断看看你中招没（无需 `sudo`）

```bash
./spotlight-dev-exclude --audit
```

### 3. 预览将要排除的目录（不修改任何系统配置）

```bash
./spotlight-dev-exclude --dry-run
```

### 4. 一键写入 Spotlight 隐私排除并重载 `mds`

```bash
sudo ./spotlight-dev-exclude --apply
```

> 生效后，如果当时正开着「系统设置」，请**关闭并重新打开**「系统设置 → 聚焦（Spotlight）→ 搜索隐私」查看完整列表。

### 5. 验证索引已清零

等待约 10–20 秒后执行：

```bash
./spotlight-dev-exclude --verify
```

常见大户目录的索引数预期会从数万 / 数十万降至 `0`。

---

## 常用命令与参数

| 命令 / 参数 | 说明 |
| :--- | :--- |
| `./spotlight-dev-exclude --audit` | 诊断当前 Spotlight 进程耗时与索引大户目录 |
| `./spotlight-dev-exclude --dry-run` | 预览待排除目录列表，不做任何修改 |
| `sudo ./spotlight-dev-exclude --apply` | 备份原配置、批量写入排除列表并重载 `mds` |
| `sudo ./spotlight-dev-exclude --list` | 查看当前已生效的全部 Spotlight 排除路径 |
| `./spotlight-dev-exclude --verify` | 抽检核心大户目录的 Spotlight 索引数量 |
| `sudo ./spotlight-dev-exclude --restore [备份路径]` | 从最近一次（或指定）备份一键回滚 |
| `--extra <路径>` | 追加额外需要排除的目录（可多次指定） |
| `--keep <路径>` | 白名单：强制保留某目录继续被索引（可多次指定） |
| `--no-library-app-support` | 不整目录排除 `~/Library/Application Support` |
| `--exclude-all-home-non-system` | 排除主目录下除 macOS 系统目录外的全部顶层目录 |
| `--config <文件路径>` | 指定自定义配置文件（默认读取 `~/.config/spotlight-dev-exclude/config.conf`） |

### 自定义配置示例

将 [config.example.conf](config.example.conf) 复制到 `~/.config/spotlight-dev-exclude/config.conf`：

```ini
# 额外排除外接 SSD 或自定义代码目录
exclude=~/MyCustomCode
exclude=/Volumes/WorkSSD/Worktrees

# 白名单：强制保留某目录不被排除
keep=~/Documents/MyNotes
```

---

## 与 Alfred / Raycast 的兼容性

- **Alfred** 与 **Raycast** 的本地文件搜索（File Search）底层均依赖 macOS Spotlight 索引。
- 本工具默认**保留** `~/Applications`、`~/Desktop`、`~/Documents`（除 Agent 工作区）、`~/Downloads`（除代码仓库）、`~/Pictures`、`~/Movies`、`~/Music`、`~/Public` 以及系统 `/Applications` 的索引。
- 排除掉数十万条代码与缓存噪音后，Alfred / Raycast 搜日常文件不仅不受影响，结果还会**更干净、更快**。

---

## 常见问题

### 提示「无法读取 VolumeConfiguration.plist」或 `Operation not permitted`

新版 macOS 的 TCC 机制保护了 `.Spotlight-V100`，即使使用 `sudo`，运行脚本的终端应用也需要拥有「完全磁盘访问权限」：

1. 打开 **系统设置 → 隐私与安全性 → 完全磁盘访问权限**；
2. 勾选你使用的终端 App（如 终端 / iTerm2 / Warp / Ghostty 等）；
3. **完全退出（`Cmd + Q`）并重新打开终端**，再次运行 `sudo ./spotlight-dev-exclude --apply`。

### 后续新建了代码项目或装了新 AI Agent 怎么办？

- **桌面端新 Agent**：因为已整目录排除 `~/Library/Application Support`，后续新装的桌面客户端自动免疫。
- **CLI 新 Agent 或散落新项目**：直接再运行一次 `sudo ./spotlight-dev-exclude --apply`（完全幂等，自动增量追加）。
- **最佳实践**：建议后续把新项目统一放在 `~/Code` 目录，或把临时 Git Worktree 放在 `~/worktrees.noindex` 目录，一劳永逸。

---

## 运行单元测试

所有测试均在临时沙盒目录中运行，不会触碰真实系统配置：

```bash
python3 -m unittest discover -s tests -v
```

## License

[MIT](LICENSE)
