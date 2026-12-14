#!/usr/bin/env sh
# SpotlightCut (spc) 一键安装脚本（兼容 POSIX sh / curl | sh）
set -eu

REPO="Alexhang1314520/SpotlightCut"
REF="${SPC_REF:-main}"
RAW_URL="https://raw.githubusercontent.com/${REPO}/${REF}/spc"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "错误：SpotlightCut (spc) 仅支持 macOS。" >&2
  exit 1
fi

tmp_file="$(mktemp /tmp/spc.install.XXXXXX)"
cleanup() {
  rm -f "$tmp_file"
}
trap cleanup EXIT

echo "正在从 GitHub 下载 SpotlightCut (spc) [${REF}]..."
curl -fsSL "$RAW_URL" -o "$tmp_file"

# 基础完整性校验，避免下载到错误页面
if ! head -n 1 "$tmp_file" | grep -q '^#!/usr/bin/env bash'; then
  echo "错误：下载的文件校验失败，请检查网络连接或版本号。" >&2
  exit 1
fi

chmod 755 "$tmp_file"

# 选择合适的安装目录
choose_install_dir() {
  if [ -n "${SPC_INSTALL_DIR:-}" ]; then
    printf '%s\n' "$SPC_INSTALL_DIR"
    return
  fi

  if [ -d "/opt/homebrew/bin" ] && [ -w "/opt/homebrew/bin" ]; then
    printf '%s\n' "/opt/homebrew/bin"
    return
  fi

  if [ -d "/usr/local/bin" ] && [ -w "/usr/local/bin" ]; then
    printf '%s\n' "/usr/local/bin"
    return
  fi

  printf '%s\n' "/usr/local/bin"
}

INSTALL_DIR="$(choose_install_dir)"
TARGET_PATH="${INSTALL_DIR%/}/spc"

if [ -d "$INSTALL_DIR" ] && [ -w "$INSTALL_DIR" ]; then
  install -m 755 "$tmp_file" "$TARGET_PATH"
elif [ -n "${SPC_INSTALL_DIR:-}" ]; then
  mkdir -p "$INSTALL_DIR"
  install -m 755 "$tmp_file" "$TARGET_PATH"
elif [ -r /dev/tty ]; then
  echo "需要管理员权限以安装到 ${TARGET_PATH}："
  sudo mkdir -p "$INSTALL_DIR" </dev/tty
  sudo install -m 755 "$tmp_file" "$TARGET_PATH" </dev/tty
else
  INSTALL_DIR="${HOME}/.local/bin"
  TARGET_PATH="${INSTALL_DIR}/spc"
  mkdir -p "$INSTALL_DIR"
  install -m 755 "$tmp_file" "$TARGET_PATH"
fi

echo ""
echo "安装完成：${TARGET_PATH}"
"$TARGET_PATH" --version || true
echo ""
echo "快速开始："
echo "  spc audit        # 一键诊断 Spotlight 进程耗时与索引大户"
echo "  spc dry-run      # 预览待排除目录（不修改系统）"
echo "  sudo spc apply   # 正式写入排除列表并重载 Spotlight"
echo "  spc verify       # 验证大户目录索引是否已清零"
