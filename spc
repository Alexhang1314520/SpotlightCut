#!/usr/bin/env bash
# SpotlightCut (spc)
# 一键诊断并批量将开发目录、AI Agent 工作区与包管理缓存加入 macOS Spotlight 隐私排除列表
# 保留 Desktop / Documents / Downloads 日常文档与系统应用，不影响 Alfred / Raycast 正常搜索
set -euo pipefail

VERSION="1.0.0"
PLIST_PATH="${SPC_PLIST_PATH:-/System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist}"
BACKUP_DIR="${SPC_BACKUP_DIR:-/tmp}"

# 默认行为开关
INCLUDE_HOME_HIDDEN=1
INCLUDE_LIBRARY_DEV=1
INCLUDE_LIBRARY_APP_SUPPORT=1
SCAN_DEV_DIRS=1
EXCLUDE_ALL_HOME_NON_SYSTEM=0
SKIP_MDS_RELOAD=0

ACTION=""
RESTORE_FILE=""
CONFIG_FILE=""
EXTRA_EXCLUDES=()
KEEP_PATHS=()

# 检测真实用户及其主目录（避免 sudo 下误指向 /var/root）
resolve_target_home() {
  if [[ -n "${TARGET_HOME_OVERRIDE:-}" ]]; then
    printf '%s\n' "${TARGET_HOME_OVERRIDE%/}"
    return
  fi

  local real_user="${SUDO_USER:-${USER:-$(id -un)}}"
  local home_dir=""

  if command -v dscl >/dev/null 2>&1; then
    home_dir="$(dscl . -read "/Users/$real_user" NFSHomeDirectory 2>/dev/null | awk '{print $2}' || true)"
  fi

  if [[ -z "$home_dir" ]]; then
    home_dir="$(eval echo "~$real_user" 2>/dev/null || echo "$HOME")"
  fi

  printf '%s\n' "${home_dir%/}"
}

TARGET_HOME="$(resolve_target_home)"
DEFAULT_CONFIG_FILE="$TARGET_HOME/.config/spotlightcut/config.conf"

usage() {
  cat <<EOF
SpotlightCut (spc) v${VERSION}
为 macOS 开发者与多开 AI Agent 用户优化 Spotlight 索引，降低 mds_stores CPU 占用并保留 Alfred / Raycast 日常文件搜索。

用法:
  spc <命令> [选项]

命令（同时兼容 --<命令> 写法）:
  audit                         诊断当前 Spotlight 进程耗时与被索引的代码/Agent 目录（无需 sudo）
  dry-run                       预览将要排除的目录列表，不修改系统配置（无需 sudo）
  apply                         备份原配置、批量写入 Spotlight 排除列表并重载 mds（需 sudo）
  list                          查看当前已生效的 Spotlight 隐私排除列表（需 sudo）
  verify                        抽检常见大户与开发目录的 Spotlight 索引数量（无需 sudo）
  restore [备份文件路径]         从最近一次（或指定）备份恢复原配置（需 sudo）
  -h, --help                    显示此帮助信息
  -v, --version                 显示版本号

选项:
  --home <路径>                 指定目标用户主目录（默认自动识别当前真实用户：${TARGET_HOME}）
  --config <文件路径>           指定配置文件路径（默认：~/.config/spotlightcut/config.conf）
  --extra <路径>                追加需要排除的自定义目录（可重复指定）
  --keep <路径>                 白名单：强制保留某个目录不被排除（可重复指定）
  --no-home-hidden              不自动排除 ~/.* 隐藏目录
  --no-library-dev              不排除 ~/Library 下的开发/缓存目录
  --no-library-app-support      保留 ~/Library/Application Support（仅排除 Caches/Developer/pnpm/Python/Logs）
  --no-scan-dev-dirs            不自动扫描主目录与 Documents/Downloads 下的代码项目
  --exclude-all-home-non-system 排除主目录下除 macOS 系统目录外的全部顶层目录（适合项目平铺在 ~ 根目录的用户）

示例:
  # 1. 先诊断本机 Spotlight 是否正在狂扫代码和 Agent 缓存
  spc audit

  # 2. 预览将要排除的目录（不会修改系统）
  spc dry-run

  # 3. 正式应用（自动备份、幂等去重、精简冗余子路径）
  sudo spc apply

  # 4. 等待十几秒后抽检是否已清零
  spc verify
EOF
}

# 解析路径（展开 ~ 与去除末尾斜杠）
normalize_path() {
  local p="$1"
  if [[ "$p" == "~" ]]; then
    p="$TARGET_HOME"
  elif [[ "$p" == "~/"* ]]; then
    p="$TARGET_HOME/${p#\~/}"
  fi
  # 保留根路径 /，其余去掉末尾 /
  if [[ "$p" != "/" ]]; then
    p="${p%/}"
  fi
  printf '%s\n' "$p"
}

# 加载可选配置文件
load_config() {
  local cfg="${CONFIG_FILE:-$DEFAULT_CONFIG_FILE}"
  [[ -f "$cfg" ]] || return 0

  while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
    # 去除首尾空白与注释
    local line
    line="$(printf '%s' "$raw_line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -z "$line" || "$line" == \#* ]] && continue

    case "$line" in
      exclude=*)
        EXTRA_EXCLUDES+=("$(normalize_path "${line#exclude=}")")
        ;;
      keep=*)
        KEEP_PATHS+=("$(normalize_path "${line#keep=}")")
        ;;
      include_home_hidden=0|include_home_hidden=false)
        INCLUDE_HOME_HIDDEN=0
        ;;
      include_library_dev=0|include_library_dev=false)
        INCLUDE_LIBRARY_DEV=0
        ;;
      include_library_app_support=0|include_library_app_support=false)
        INCLUDE_LIBRARY_APP_SUPPORT=0
        ;;
      scan_dev_dirs=0|scan_dev_dirs=false)
        SCAN_DEV_DIRS=0
        ;;
      exclude_all_home_non_system=1|exclude_all_home_non_system=true)
        EXCLUDE_ALL_HOME_NON_SYSTEM=1
        ;;
    esac
  done < "$cfg"
}

# 判断目录是否命中白名单（精确匹配）
is_kept() {
  local candidate="$1"
  local k
  for k in "${KEEP_PATHS[@]:-}"; do
    [[ -z "$k" ]] && continue
    if [[ "$candidate" == "$k" ]]; then
      return 0
    fi
  done
  return 1
}

# 判断目录是否具备代码仓库 / 开发项目 / AI Agent 工作区特征
is_dev_or_agent_dir() {
  local dir="$1"
  local name
  name="$(basename "$dir")"

  # 1. 常见代码工程标记文件/目录
  local marker
  for marker in \
    ".git" "package.json" "node_modules" "pnpm-lock.yaml" "yarn.lock" "bun.lockb" \
    "pyproject.toml" "requirements.txt" "setup.py" "Pipfile" ".venv" "venv" \
    "go.mod" "Cargo.toml" "pom.xml" "build.gradle" "build.gradle.kts" \
    "Gemfile" "composer.json" "Makefile" "CMakeLists.txt" "Dockerfile" "docker-compose.yml"
  do
    if [[ -e "$dir/$marker" ]]; then
      return 0
    fi
  done

  # 2. 常见开发者总目录或 AI Agent 工作区命名（忽略大小写）
  local lower_name
  lower_name="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  case "$lower_name" in
    code|projects|project|dev|developer|workspace|workspaces|worktrees|repos|src|go|node_modules|\
    codex|cline|qoder|claude|cursor|windsurf|antigravity|conductor|trae|trae-cn|trae_projects|\
    cascadeprojects|codebuddy|codegeexprojects|zcodeproject|cakeprojects|default-workspace|dbworkspace|workbuddy*)
      return 0
      ;;
  esac

  return 1
}

# 收集全部待排除目录（按行输出，已应用白名单与存在性检查）
collect_targets() {
  local -a raw_targets=()
  local d name

  # 1. 主目录下所有隐藏目录（自动覆盖全部 CLI Agent 与包缓存，仅跳过 .Trash）
  if [[ "$INCLUDE_HOME_HIDDEN" -eq 1 ]]; then
    shopt -s nullglob
    for d in "$TARGET_HOME"/.*; do
      [[ -d "$d" ]] || continue
      name="$(basename "$d")"
      case "$name" in
        "."|".."|".Trash")
          continue
          ;;
      esac
      raw_targets+=("$d")
    done
    shopt -u nullglob
  fi

  # 2. ~/Library 下开发与桌面 Agent 运行时目录（保留 Mail / Group Containers / Mobile Documents 等苹果系统索引）
  if [[ "$INCLUDE_LIBRARY_DEV" -eq 1 ]]; then
    local -a library_dirs=(
      "$TARGET_HOME/Library/Caches"
      "$TARGET_HOME/Library/Developer"
      "$TARGET_HOME/Library/pnpm"
      "$TARGET_HOME/Library/Python"
      "$TARGET_HOME/Library/Logs"
    )
    if [[ "$INCLUDE_LIBRARY_APP_SUPPORT" -eq 1 ]]; then
      library_dirs=("$TARGET_HOME/Library/Application Support" "${library_dirs[@]}")
    fi
    for d in "${library_dirs[@]}"; do
      [[ -d "$d" ]] && raw_targets+=("$d")
    done
  fi

  # 3. 扫描主目录顶层非系统目录（智能识别代码项目，或开启全量模式）
  if [[ "$SCAN_DEV_DIRS" -eq 1 || "$EXCLUDE_ALL_HOME_NON_SYSTEM" -eq 1 ]]; then
    shopt -s nullglob
    for d in "$TARGET_HOME"/*; do
      [[ -d "$d" ]] || continue
      name="$(basename "$d")"
      case "$name" in
        Applications|"Applications (Parallels)"|Desktop|Documents|Downloads|Library|Movies|Music|Pictures|Public)
          continue
          ;;
      esac
      if [[ "$EXCLUDE_ALL_HOME_NON_SYSTEM" -eq 1 ]] || is_dev_or_agent_dir "$d"; then
        raw_targets+=("$d")
      fi
    done

    # 同时扫描 ~/Documents 和 ~/Downloads 下一级子目录中的代码项目/Agent 工作区（保留其他日常文件）
    if [[ "$SCAN_DEV_DIRS" -eq 1 ]]; then
      for parent in "$TARGET_HOME/Documents" "$TARGET_HOME/Downloads"; do
        [[ -d "$parent" ]] || continue
        for d in "$parent"/*; do
          [[ -d "$d" ]] || continue
          if is_dev_or_agent_dir "$d"; then
            raw_targets+=("$d")
          fi
        done
      done
    fi
    shopt -u nullglob
  fi

  # 4. 追加用户自定义目录
  for d in "${EXTRA_EXCLUDES[@]:-}"; do
    [[ -n "$d" && -d "$d" ]] && raw_targets+=("$d")
  done

  # 去重并过滤白名单
  local -a final_targets=()
  local item
  for item in "${raw_targets[@]:-}"; do
    [[ -z "$item" ]] && continue
    item="$(normalize_path "$item")"
    if is_kept "$item"; then
      continue
    fi
    final_targets+=("$item")
  done

  if [[ "${#final_targets[@]}" -gt 0 ]]; then
    printf '%s\n' "${final_targets[@]}" | awk '!seen[$0]++'
  fi
}

# 检查 root 与完全磁盘访问权限
check_access() {
  if [[ "$EUID" -ne 0 && "$PLIST_PATH" == /System/Volumes/Data/* ]]; then
    echo "错误：读写 $PLIST_PATH 需要管理员权限，请使用 sudo 运行：" >&2
    echo "  sudo $0 $ACTION" >&2
    exit 1
  fi

  if [[ ! -r "$PLIST_PATH" ]]; then
    echo "无法读取 $PLIST_PATH（通常是因为当前终端没有「完全磁盘访问权限」）。" >&2
    echo "" >&2
    echo "请按以下步骤授权后重试：" >&2
    echo "  1. 打开「系统设置 → 隐私与安全性 → 完全磁盘访问权限」" >&2
    echo "  2. 开启你当前使用的终端 App（如 终端 / iTerm2 / Warp / Ghostty 等）" >&2
    echo "  3. 完全退出并重新打开终端后再次运行：sudo spc apply" >&2
    exit 2
  fi
}

# 一键诊断当前 Mac 的 Spotlight 索引开销与命中大户
run_audit() {
  echo "=== macOS Spotlight 开发者索引诊断 ==="
  echo "目标主目录：$TARGET_HOME"
  if command -v sw_vers >/dev/null 2>&1; then
    echo "系统版本：$(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  fi
  echo ""

  echo "--- 1. Spotlight 索引状态 ---"
  mdutil -s / 2>&1 || true
  echo ""

  echo "--- 2. Spotlight 相关进程当前占用与累计 CPU 时间 ---"
  ps -eo pid,pcpu,pmem,etime,time,comm | grep -E "PID|mds|mdworker|corespotlightd|spotlightknowledged" | grep -v grep || true
  echo ""

  echo "--- 3. 抽检常见隐藏缓存 / AI Agent 目录已被 Spotlight 索引的文件数 ---"
  local d cnt
  for d in \
    "$TARGET_HOME/.rustup" "$TARGET_HOME/.npm" "$TARGET_HOME/.cargo" "$TARGET_HOME/.local" \
    "$TARGET_HOME/.cache" "$TARGET_HOME/.gemini" "$TARGET_HOME/.claude" "$TARGET_HOME/.codex" \
    "$TARGET_HOME/.dsh" "$TARGET_HOME/.cursor" "$TARGET_HOME/.trae" "$TARGET_HOME/.windsurf" \
    "$TARGET_HOME/.opencode" "$TARGET_HOME/.openclaw"
  do
    if [[ -d "$d" ]]; then
      cnt="$(mdfind -onlyin "$d" -count 'kMDItemFSName == "*"' 2>/dev/null || echo "0")"
      printf '  %-42s %s\n' "$d" "$cnt"
    fi
  done
  echo ""

  echo "--- 4. 非隐藏目录被索引的代码文件概览 ---"
  local pkg_cnt code_cnt
  pkg_cnt="$(mdfind -onlyin "$TARGET_HOME" -count 'kMDItemFSName == "package.json"' 2>/dev/null || echo "0")"
  code_cnt="$(mdfind -onlyin "$TARGET_HOME" -count 'kMDItemFSName == "*.ts" || kMDItemFSName == "*.js" || kMDItemFSName == "*.py"' 2>/dev/null || echo "0")"
  echo "  被索引的 package.json 数量：$pkg_cnt"
  echo "  被索引的 .ts/.js/.py 文件数：$code_cnt"
  echo ""
  echo "  被索引源码/JSON 最多的顶层目录 TOP 15："
  mdfind -onlyin "$TARGET_HOME" 'kMDItemFSName == "*.ts" || kMDItemFSName == "*.js" || kMDItemFSName == "*.py" || kMDItemFSName == "*.json"' 2>/dev/null \
    | sed "s|^$TARGET_HOME/||" | cut -d'/' -f1 | sort | uniq -c | sort -rn | head -n 15 || true
}

run_verify() {
  echo "=== 抽检常见大户与开发目录的 Spotlight 索引数量（预期降为 0）==="
  local d cnt
  for d in \
    "$TARGET_HOME/.dsh" \
    "$TARGET_HOME/.rustup" \
    "$TARGET_HOME/.npm" \
    "$TARGET_HOME/.cargo" \
    "$TARGET_HOME/.gemini" \
    "$TARGET_HOME/.claude" \
    "$TARGET_HOME/.codex" \
    "$TARGET_HOME/.cursor"
  do
    if [[ -d "$d" ]]; then
      cnt="$(mdfind -onlyin "$d" -count 'kMDItemFSName == "*"' 2>/dev/null || echo "N/A")"
      printf '  %-42s -> %s\n' "$d" "$cnt"
    fi
  done

  if [[ -d "$TARGET_HOME/Library/Application Support" ]]; then
    cnt="$(mdfind -onlyin "$TARGET_HOME/Library/Application Support" -count 'kMDItemFSName == "*.ts" || kMDItemFSName == "*.js" || kMDItemFSName == "*.py" || kMDItemFSName == "*.json"' 2>/dev/null || echo "N/A")"
    printf '  %-42s -> %s\n' "$TARGET_HOME/Library/Application Support" "$cnt"
  fi
}

# 解析命令行参数（同时支持 spc audit 与 spc --audit）
while [[ $# -gt 0 ]]; do
  case "$1" in
    audit|--audit)
      ACTION="--audit"
      shift
      ;;
    dry-run|--dry-run)
      ACTION="--dry-run"
      shift
      ;;
    apply|--apply)
      ACTION="--apply"
      shift
      ;;
    list|--list)
      ACTION="--list"
      shift
      ;;
    verify|--verify)
      ACTION="--verify"
      shift
      ;;
    restore|--restore)
      ACTION="--restore"
      if [[ $# -ge 2 && "$2" != -* ]]; then
        RESTORE_FILE="$2"
        shift 2
      else
        shift
      fi
      ;;
    --home)
      TARGET_HOME="$(normalize_path "$2")"
      DEFAULT_CONFIG_FILE="$TARGET_HOME/.config/spotlightcut/config.conf"
      shift 2
      ;;
    --config)
      CONFIG_FILE="$2"
      shift 2
      ;;
    --extra)
      EXTRA_EXCLUDES+=("$(normalize_path "$2")")
      shift 2
      ;;
    --keep)
      KEEP_PATHS+=("$(normalize_path "$2")")
      shift 2
      ;;
    --no-home-hidden)
      INCLUDE_HOME_HIDDEN=0
      shift
      ;;
    --no-library-dev)
      INCLUDE_LIBRARY_DEV=0
      shift
      ;;
    --no-library-app-support)
      INCLUDE_LIBRARY_APP_SUPPORT=0
      shift
      ;;
    --no-scan-dev-dirs)
      SCAN_DEV_DIRS=0
      shift
      ;;
    --exclude-all-home-non-system)
      EXCLUDE_ALL_HOME_NON_SYSTEM=1
      shift
      ;;
    --skip-mds-reload)
      SKIP_MDS_RELOAD=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -v|--version)
      echo "SpotlightCut (spc) v${VERSION}"
      exit 0
      ;;
    *)
      echo "未知参数：$1" >&2
      echo "请运行 $0 --help 查看用法。" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$ACTION" ]]; then
  usage
  exit 1
fi

# 加载配置文件（命令行参数覆盖配置文件逻辑由开关组合完成）
load_config

case "$ACTION" in
  --audit)
    run_audit
    ;;

  --dry-run)
    echo "=== 预览模式（不会修改任何系统配置）==="
    echo "目标主目录：$TARGET_HOME"
    target_list="$(collect_targets)"
    if [[ -z "$target_list" ]]; then
      echo "未检测到任何需要排除的目录。"
      exit 0
    fi
    count="$(printf '%s\n' "$target_list" | wc -l | tr -d ' ')"
    echo "共将排除 ${count} 个目录（完整保留 Desktop / Documents 日常文件 / Downloads 日常文件 / Applications / Pictures / Movies / Music / Public）："
    echo ""
    printf '%s\n' "$target_list"
    ;;

  --list)
    check_access
    /usr/bin/python3 - "$PLIST_PATH" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)
exclusions = data.get("Exclusions", [])
print(f"当前 Spotlight 排除目录共 {len(exclusions)} 项：")
for item in exclusions:
    print(" ", item)
PY
    ;;

  --verify)
    run_verify
    ;;

  --apply)
    check_access

    backup_ts="$(date +%Y%m%d-%H%M%S)"
    backup_file="${BACKUP_DIR%/}/VolumeConfiguration.plist.bak.${backup_ts}"
    backup_idx=1
    while [[ -e "$backup_file" ]]; do
      backup_file="${BACKUP_DIR%/}/VolumeConfiguration.plist.bak.${backup_ts}.${backup_idx}"
      backup_idx=$((backup_idx + 1))
    done
    cp -p "$PLIST_PATH" "$backup_file"
    echo "已备份原配置至：$backup_file"

    tmp_list="$(mktemp /tmp/spotlight_targets.XXXXXX)"
    trap 'rm -f "$tmp_list"' EXIT
    collect_targets > "$tmp_list"

    /usr/bin/python3 - "$PLIST_PATH" "$tmp_list" <<'PY'
import plistlib, sys

plist_path = sys.argv[1]
list_path = sys.argv[2]

with open(list_path, "r", encoding="utf-8") as f:
    new_paths = [line.strip().rstrip("/") for line in f if line.strip()]

if not new_paths:
    print("错误：未收集到任何需要排除的目录，已中止写入。", file=sys.stderr)
    sys.exit(1)

with open(plist_path, "rb") as f:
    raw = f.read()
    fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist") else plistlib.FMT_XML
    data = plistlib.loads(raw)

old_exclusions = [p.rstrip("/") for p in data.get("Exclusions", []) if isinstance(p, str)]
merged = []
seen = set()
for p in old_exclusions + new_paths:
    if p and p not in seen:
        merged.append(p)
        seen.add(p)

# 自动精简已被父目录覆盖的冗余子路径
merged_set = set(merged)
cleaned = []
pruned = 0
for p in merged:
    parts = p.split("/")
    covered_by_parent = False
    for i in range(2, len(parts)):
        parent = "/".join(parts[:i])
        if parent in merged_set:
            covered_by_parent = True
            break
    if covered_by_parent:
        pruned += 1
    else:
        cleaned.append(p)

old_set = set(old_exclusions)
added = sum(1 for p in cleaned if p not in old_set)
data["Exclusions"] = cleaned

with open(plist_path, "wb") as f:
    plistlib.dump(data, f, fmt=fmt)

print(f"写入成功：新增排除 {added} 项，精简冗余子项 {pruned} 项，当前总计 {len(cleaned)} 项。")
PY

    if [[ "$SKIP_MDS_RELOAD" -eq 0 ]]; then
      echo "正在通知 Spotlight 重载配置..."
      launchctl kickstart -k system/com.apple.metadata.mds 2>/dev/null || killall mds 2>/dev/null || true
      sleep 2
      mdutil -s / || true
    fi
    echo ""
    echo "完成！请关闭并重新打开「系统设置 → 聚焦 → 搜索隐私」查看，稍等十几秒后可运行："
    echo "  spc verify"
    ;;

  --restore)
    check_access
    if [[ -z "$RESTORE_FILE" ]]; then
      RESTORE_FILE="$(ls -t "${BACKUP_DIR%/}"/VolumeConfiguration.plist.bak.* 2>/dev/null | head -n 1 || true)"
    fi
    if [[ -z "$RESTORE_FILE" || ! -f "$RESTORE_FILE" ]]; then
      echo "未找到可恢复的备份文件。" >&2
      exit 1
    fi
    cp -p "$RESTORE_FILE" "$PLIST_PATH"
    if [[ "$SKIP_MDS_RELOAD" -eq 0 ]]; then
      launchctl kickstart -k system/com.apple.metadata.mds 2>/dev/null || killall mds 2>/dev/null || true
    fi
    echo "已从备份恢复：$RESTORE_FILE"
    ;;
esac
