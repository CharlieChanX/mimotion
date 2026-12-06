#!/usr/bin/env bash
# 从本机把「每天 10 次触发刷步数」装到一台云服务器（Linux，需能 curl api.github.com）。
#
#   HOST=43.163.238.167 ./tools/cloud-cron/install.sh
#   HOST=root@1.2.3.4 REPO=你的名/mimotion TOKEN_FILE=~/.mimotion-token ./tools/cloud-cron/install.sh
#
# TOKEN_FILE 里只能有一行：一个 fine-grained PAT（Actions: Read and write，只授权本仓库）。
set -euo pipefail

HOST="${HOST:?用法: HOST=user@ip ./tools/cloud-cron/install.sh}"
REPO="${REPO:-CharlieChanX/mimotion}"
WORKFLOW="${WORKFLOW:-shuabushu.yml}"
TOKEN_FILE="${TOKEN_FILE:-$HOME/dsh/.mimotion-token}"
HOURS="${HOURS:-0,2,4,7,9,12,15,18,20,22}"
MINUTE="${MINUTE:-10}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

[ -f "$TOKEN_FILE" ] || { echo "缺 token 文件：$TOKEN_FILE
先建一个 fine-grained PAT（Actions: Read and write，只勾 $REPO），把 token 单独一行存进该文件并 chmod 600。" >&2; exit 1; }
[ "$(wc -c < "$TOKEN_FILE" | tr -d ' ')" -lt 2000 ] || { echo "$TOKEN_FILE 太大，确认里面只有 token 一行" >&2; exit 1; }

echo "==> 1/5 准备服务器目录"
ssh "$HOST" 'install -d -m 700 /etc/mimotion'

echo "==> 2/5 上传 token 与脚本"
scp -q "$TOKEN_FILE" "$HOST:/etc/mimotion/token"
scp -q "$HERE/mimotion-trigger.sh" "$HOST:/usr/local/bin/mimotion-trigger.sh"
ssh "$HOST" 'chmod 600 /etc/mimotion/token && chmod 755 /usr/local/bin/mimotion-trigger.sh'

echo "==> 3/5 立刻试跑一次"
if ! ssh "$HOST" "REPO=$REPO WORKFLOW=$WORKFLOW /usr/local/bin/mimotion-trigger.sh"; then
  echo "试跑失败，先别装定时。上面是服务器返回的错误。" >&2
  exit 1
fi

echo "==> 4/5 写 crontab（保留已有条目）"
ssh "$HOST" "HOURS='$HOURS' MINUTE='$MINUTE' REPO='$REPO' WORKFLOW='$WORKFLOW' bash -s" <<'REMOTE'
set -euo pipefail
LINE="${MINUTE} ${HOURS} * * * REPO=${REPO} WORKFLOW=${WORKFLOW} /usr/local/bin/mimotion-trigger.sh >> /var/log/mimotion-cron.log 2>&1"
current=$(crontab -l 2>/dev/null || true)
echo "$current" | grep -v 'mimotion-trigger.sh' > /tmp/crontab.new || true
echo "$LINE" >> /tmp/crontab.new
# 去掉可能的空行
sed -i '/^$/d' /tmp/crontab.new
crontab /tmp/crontab.new
rm -f /tmp/crontab.new
echo "已写入：$LINE"
REMOTE

echo "==> 5/5 校验"
ssh "$HOST" "crontab -l | grep mimotion; echo '---'; command -v curl >/dev/null && echo 'curl ok'"

echo
echo "完成。服务器 $(echo "$HOURS" | tr ',' '\n' | wc -l | tr -d ' ') 个整点的 :${MINUTE} 触发，日志 /var/log/mimotion-cron.log"
echo "记得停掉本机那份：./tools/install-launchd.sh uninstall"
