#!/usr/bin/env bash
# 审计 mimotion 的 Actions 实际触发情况：设计上一天该触发多少次 vs GitHub 实际给了多少次。
#
# 用法:
#   ./tools/audit-runs.sh            # 默认最近 7 天
#   ./tools/audit-runs.sh 14         # 最近 14 天
#   REPO=你的用户名/mimotion ./tools/audit-runs.sh
#
# 依赖: gh（已登录，有该仓库读权限）、python3
set -euo pipefail

REPO="${REPO:-CharlieChanX/mimotion}"
DAYS="${1:-7}"

command -v gh >/dev/null 2>&1 || { echo "缺少 gh CLI：brew install gh && gh auth login" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "缺少 python3" >&2; exit 1; }

case "$(uname -s)" in
  Darwin) SINCE=$(date -u -v-"${DAYS}"d '+%Y-%m-%d') ;;
  *)      SINCE=$(date -u -d "${DAYS} days ago" '+%Y-%m-%d') ;;
esac

echo "# 仓库: ${REPO}    统计起始(UTC): ${SINCE}    天数: ${DAYS}"

# 设计值：仓库里所有 workflow 的 cron 小时数之和 = 理论上每天应该触发的次数
EXPECTED=$(grep -h -- "- cron:" .github/workflows/*.yml 2>/dev/null \
  | sed -E "s/.*- cron: '([^']+)'.*/\1/" \
  | awk '{n=split($2,a,","); s+=n; f++} END {printf "%d %d\n", s, f}')
EXPECTED_SUM=${EXPECTED%% *}
CRON_FILES=${EXPECTED##* }

echo "# 设计值: ${CRON_FILES} 个带 cron 的 workflow，合计 ${EXPECTED_SUM} 个触发点/天（UTC 小时表）"
echo

# 服务端按日期过滤，避免把整个历史翻一遍
gh api "repos/${REPO}/actions/runs?per_page=100&created=%3E%3D${SINCE}" --paginate \
  --jq '.workflow_runs[] | [.created_at[0:10], .name, .event] | @tsv' \
  > /tmp/mimotion-runs.tsv

python3 - "$SINCE" "$EXPECTED_SUM" <<'PY'
import collections, sys

since, expected = sys.argv[1], int(sys.argv[2])
rows = []
for line in open('/tmp/mimotion-runs.tsv', encoding='utf-8'):
    day, name, event = line.rstrip('\n').split('\t')
    if day >= since:
        rows.append((day, name, event))

if not rows:
    print('没有符合条件的运行记录。')
    raise SystemExit

per_day_event = collections.defaultdict(collections.Counter)
per_day_name = collections.defaultdict(collections.Counter)
for day, name, event in rows:
    per_day_event[day][event] += 1
    if event == 'schedule':
        per_day_name[day][name] += 1

days = sorted(per_day_event)

print('## 1) 每天实际触发次数（按事件类型）')
print()
print(f"{'日期(UTC)':<12}{'schedule':>10}{'workflow_dispatch':>20}{'workflow_run':>14}{'schedule/设计值':>18}")
for d in days:
    e = per_day_event[d]
    sched = e.get('schedule', 0)
    print(f"{d:<12}{sched:>10}{e.get('workflow_dispatch', 0):>20}{e.get('workflow_run', 0):>14}{f'{sched}/{expected}':>18}")

print()
print('## 2) 每天每个 workflow 被 schedule 唤醒几次')
names = sorted({n for d in per_day_name.values() for n in d})
print(f"{'workflow':<12}" + ''.join(f'{d[5:]:>9}' for d in days))
for n in names:
    print(f'{n:<12}' + ''.join(f'{per_day_name[d].get(n, 0):>9}' for d in days))
print()
print('提示: 如果某个 workflow 每天只有 1 次、且时间与 cron 里的整点对不上，')
print('      说明是 GitHub 调度器延迟/丢单后的一次性冲刷，不是 cron 写错。')
PY

rm -f /tmp/mimotion-runs.tsv
