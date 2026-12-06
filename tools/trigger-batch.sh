#!/usr/bin/env bash
# 一次性触发全部刷步数 workflow —— 用来给「外部定时器」当执行体（本机 launchd / DSH 定时任务 / 云函数）。
#
# 为什么需要它：GitHub 自己的 schedule 每天只给这个仓库 1~3 次，而且丢单不补跑；
# 用 API 打 workflow_dispatch 则不受调度器影响。现有 9 个 workflow 本来就带
# `workflow_dispatch:`，所以**不需要改任何仓库文件、不需要 workflow 权限**。
#
# 用法:
#   ./tools/trigger-batch.sh                    # 全部 9 个
#   WORKFLOWS="run1.yml" ./tools/trigger-batch.sh   # 只触发一个（测试用）
#   REPO=你的名/mimotion SLEEP=5 ./tools/trigger-batch.sh
set -uo pipefail

REPO="${REPO:-CharlieChanX/mimotion}"
# 每个 workflow 之间间隔 45 秒：9 个 workflow 同时跑完会一起去改 cron.yml 并 push，
# 挤在一起就会互相把推送顶掉（Random Cron 变红叉，不影响刷步数本身）。
SLEEP="${SLEEP:-45}"

command -v gh >/dev/null 2>&1 || { echo "找不到 gh CLI" >&2; exit 1; }

# 不带 WORKFLOWS 时自动发现仓库里所有名字以「刷步数」开头的 workflow：
# 现在能发现 run.yml + run1~8.yml（9 个），把合并版 shuabushu.yml 推上去之后
# 会自动变成只发现它一个 —— 无论推没推合并版，这个脚本都不用改。
if [ -z "${WORKFLOWS:-}" ]; then
  WORKFLOWS=$(gh api "repos/${REPO}/actions/workflows?per_page=100" \
    --jq '.workflows[] | select(.name | startswith("刷步数")) | .path' \
    | sed 's|^\.github/workflows/||')
  [ -n "$WORKFLOWS" ] || { echo "仓库里没找到名字以「刷步数」开头的 workflow" >&2; exit 1; }
  echo "自动发现 $(echo "$WORKFLOWS" | wc -l | tr -d ' ') 个 workflow"
fi

ok=0
fail=0
for wf in $WORKFLOWS; do
  if out=$(gh workflow run "$wf" -R "$REPO" 2>&1); then
    echo "ok   $wf"
    ok=$((ok + 1))
  else
    echo "FAIL $wf : $out" >&2
    fail=$((fail + 1))
  fi
  sleep "$SLEEP"
done

echo "触发完成：成功 ${ok}，失败 ${fail}"
[ "$fail" -eq 0 ]
