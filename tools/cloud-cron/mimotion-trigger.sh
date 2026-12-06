#!/usr/bin/env bash
# 云服务器上的定时执行体：调 GitHub API 触发刷步数 workflow。
# 由 cron 每天调用，不依赖 GitHub 自己的 schedule（那个每天只给 1~3 次且丢单不补跑）。
#
# 依赖：curl；凭证文件 /etc/mimotion/token（600，内容是一个 fine-grained PAT，
#       权限只需要 Actions: Read and write，仓库只勾 CharlieChanX/mimotion）。
set -uo pipefail

TOKEN_FILE="${TOKEN_FILE:-/etc/mimotion/token}"
REPO="${REPO:-CharlieChanX/mimotion}"
WORKFLOW="${WORKFLOW:-shuabushu.yml}"
REF="${REF:-master}"

log() { echo "$(date '+%F %T %Z') $*"; }

if [ ! -r "$TOKEN_FILE" ]; then
  log "ERROR 读不到凭证文件 $TOKEN_FILE"
  exit 1
fi
TOKEN=$(tr -d ' \r\n' < "$TOKEN_FILE")
[ -n "$TOKEN" ] || { log "ERROR 凭证文件是空的"; exit 1; }

resp=$(mktemp)
code=$(curl -sS -m 30 -o "$resp" -w '%{http_code}' -X POST \
  -H 'Accept: application/vnd.github+json' \
  -H "Authorization: Bearer ${TOKEN}" \
  -H 'X-GitHub-Api-Version: 2022-11-28' \
  "https://api.github.com/repos/${REPO}/actions/workflows/${WORKFLOW}/dispatches" \
  -d "{\"ref\":\"${REF}\"}")

case "$code" in
  204) log "OK   已触发 ${WORKFLOW} @ ${REF}" ;;
  401) log "ERROR 401 token 无效或已过期（重新生成 PAT）"; cat "$resp"; rm -f "$resp"; exit 1 ;;
  403) log "ERROR 403 token 缺 Actions:write 权限，或被 GitHub 限流"; cat "$resp"; rm -f "$resp"; exit 1 ;;
  404) log "ERROR 404 仓库/分支/workflow 名字不对，或该 workflow 不在默认分支"; cat "$resp"; rm -f "$resp"; exit 1 ;;
  *)   log "ERROR HTTP ${code}"; cat "$resp"; rm -f "$resp"; exit 1 ;;
esac
rm -f "$resp"
