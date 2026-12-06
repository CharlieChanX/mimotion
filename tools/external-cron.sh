#!/usr/bin/env bash
# 用 GitHub API 触发「刷步数」workflow —— 当 GitHub 自己的 schedule 靠不住时的兜底方案。
#
# 用法:
#   GH_PAT=github_pat_xxx ./tools/external-cron.sh
#   GH_PAT=xxx OWNER=你的用户名 REPO=mimotion ./tools/external-cron.sh
#
# 需要的 token 权限（fine-grained）:
#   Repository access: 仅选中这个仓库
#   Permissions: Actions = Read and write
# 完整说明见 docs/SCHEDULE.md
set -euo pipefail

OWNER="${OWNER:-CharlieChanX}"
REPO="${REPO:-mimotion}"
WORKFLOW="${WORKFLOW:-shuabushu.yml}"
REF="${REF:-master}"

: "${GH_PAT:?请设置 GH_PAT 环境变量（需要 Actions: read/write 权限的 token）}"

code=$(curl -sS -o /tmp/mimotion-dispatch.out -w '%{http_code}' -X POST \
  -H 'Accept: application/vnd.github+json' \
  -H "Authorization: Bearer ${GH_PAT}" \
  -H 'X-GitHub-Api-Version: 2022-11-28' \
  "https://api.github.com/repos/${OWNER}/${REPO}/actions/workflows/${WORKFLOW}/dispatches" \
  -d "{\"ref\":\"${REF}\"}")

case "$code" in
  204) echo "已触发 ${OWNER}/${REPO} 的 ${WORKFLOW} @ ${REF}（HTTP 204）" ;;
  401) echo "失败 HTTP 401：token 无效或已过期" >&2; cat /tmp/mimotion-dispatch.out >&2; exit 1 ;;
  403) echo "失败 HTTP 403：token 缺少 Actions:write 权限（或触发了滥用限制）" >&2; cat /tmp/mimotion-dispatch.out >&2; exit 1 ;;
  404) echo "失败 HTTP 404：仓库/分支/workflow 名字不对，或 fork 里 Actions 还没启用" >&2; cat /tmp/mimotion-dispatch.out >&2; exit 1 ;;
  *)   echo "失败 HTTP ${code}" >&2; cat /tmp/mimotion-dispatch.out >&2; exit 1 ;;
esac
rm -f /tmp/mimotion-dispatch.out
