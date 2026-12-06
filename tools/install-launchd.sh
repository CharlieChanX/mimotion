#!/usr/bin/env bash
# 把「每天 10 次触发刷步数」装成本机 launchd 定时任务（macOS）。
#
#   ./tools/install-launchd.sh install     # 安装并立即生效
#   ./tools/install-launchd.sh status      # 看是否在跑、下次时间、最近日志
#   ./tools/install-launchd.sh uninstall   # 卸载
#
# 为什么不用 GitHub 的 schedule：它每天只给 1~3 次且丢单不补跑（见 docs/SCHEDULE.md）。
# 本脚本只调用 GitHub API 触发已有的 workflow_dispatch，不需要 workflow 权限、不改仓库文件。
set -euo pipefail

LABEL="com.mimotion.batch"
REPO="${REPO:-CharlieChanX/mimotion}"
PLIST_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/launchd/${LABEL}.plist"
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/trigger-batch.sh"
DEST="${HOME}/Library/LaunchAgents/${LABEL}.plist"
LOG="${HOME}/Library/Logs/mimotion-batch.log"

usage() { sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1; }

status() {
  if launchctl print "gui/$(id -u)/${LABEL}" >/dev/null 2>&1; then
    echo "已加载 ${LABEL}"
    launchctl print "gui/$(id -u)/${LABEL}" | grep -E "state|runs|last exit" | sed 's/^[[:space:]]*/  /'
  else
    echo "未加载 ${LABEL}（plist 在 ${DEST}）"
  fi
  echo "--- 最近日志 ${LOG} ---"
  [ -f "$LOG" ] && tail -n 12 "$LOG" || echo "（还没有日志）"
}

install_job() {
  command -v gh >/dev/null 2>&1 || { echo "找不到 gh CLI：brew install gh && gh auth login" >&2; exit 1; }
  gh auth status >/dev/null 2>&1 || { echo "gh 未登录：gh auth login" >&2; exit 1; }
  [ -x "$SCRIPT" ] || chmod +x "$SCRIPT"

  mkdir -p "${HOME}/Library/LaunchAgents" "${HOME}/Library/Logs"
  GH_BIN="$(command -v gh)"
  TPL_PATH="$(dirname "$GH_BIN"):/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

  python3 - "$PLIST_SRC" "$DEST" "$SCRIPT" "$TPL_PATH" "$HOME" "$REPO" "$LOG" <<'PY'
import sys
src, dest, script, path, home, repo, log = sys.argv[1:8]
tpl = open(src, encoding='utf-8').read()
out = (tpl.replace('__SCRIPT__', script)
          .replace('__PATH__', path)
          .replace('__HOME__', home)
          .replace('__REPO__', repo)
          .replace('__LOG__', log))
open(dest, 'w', encoding='utf-8').write(out)
print('写入', dest)
PY

  plutil -lint "$DEST" >/dev/null
  launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$DEST"
  launchctl enable "gui/$(id -u)/${LABEL}"
  TIMES=$(plutil -p "$DEST" | awk '/"Hour" =>/{h=$3} /"Minute" =>/{m=$3; if (h!="") printf "%02d:%02d ", h, m}')
  echo "已安装并启用：每天 ${TIMES}（本机时区）触发 ${REPO}"
  echo "立即试跑一次：launchctl kickstart -k gui/$(id -u)/${LABEL}"
}

uninstall_job() {
  launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
  rm -f "$DEST"
  echo "已卸载 ${LABEL}"
}

case "${1:-}" in
  install)   install_job ;;
  status)    status ;;
  uninstall) uninstall_job ;;
  *)         usage ;;
esac
