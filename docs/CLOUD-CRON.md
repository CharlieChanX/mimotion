# 把定时触发搬到云上

目标：不再依赖这台 Mac 开机，也让触发次数稳定在每天 10 次。

## 0. 为什么必须有"外部定时器"

GitHub 自己的 `schedule` 只承诺「可能延迟、队列里的作业可能被丢弃」，没有补跑（见 [SCHEDULE.md](SCHEDULE.md)）。
实测这个仓库每天只拿到 1~3 批。**任何**方案的关键都是：由仓库外的东西按点调用下面这个接口。

```
POST https://api.github.com/repos/CharlieChanX/mimotion/actions/workflows/shuabushu.yml/dispatches
Authorization: Bearer <PAT>
Body: {"ref":"master"}
```

所以「还需要做什么」的答案是：**只差一个 token**，其余都已经就绪。

## 1. 方案对比

| 方案 | 需要什么 | 成本 | 备注 |
| --- | --- | --- | --- |
| **自己的 VPS（已就绪）** | 一个 PAT | 免费（机器已经有了） | 实测到 api.github.com 约 40ms；时区本来就是 Asia/Shanghai，cron 直接按北京时间写 |
| cron-job.org | 注册 + 一个 PAT | 免费 | 不用管机器，但 token 存在第三方 |
| Cloudflare Worker | 账号 + PAT | 免费 | 工程上最干净，需要 wrangler 登录 |
| 工作流自触发链 | 复用仓库里的 `secrets.PAT` | 免费但每天占 24h runner | 不需要新 token，但给公共仓库空转 runner 不礼貌，也不够稳 |

已选：**VPS**（43.163.238.167，Asia/Shanghai，curl 可用，`/etc/mimotion` 与 `/usr/local/bin/mimotion-trigger.sh` 已装好）。

## 2. 只差这一步：建一个最小权限 PAT

1. 打开 <https://github.com/settings/personal-access-tokens/new>
2. **Token name**：`mimotion-cron`
3. **Expiration**：1 year（到期需要换，见第 5 节）
4. **Repository access**：Only select repositories → 只勾 `CharlieChanX/mimotion`
5. **Permissions → Repository permissions**：
   - `Actions` = **Read and write**（必须有）
   - `Metadata` = Read-only（自动带上）
   - 其它一律 No access
6. Generate token，复制 `github_pat_...`，**只存到本机文件里**：

```bash
printf '%s' 'github_pat_xxx' > ~/dsh/.mimotion-token
chmod 600 ~/dsh/.mimotion-token
```

> 别贴到聊天记录、别提交进仓库。这个 token 只能触发这一个仓库的 workflow，泄露的损失面很小，但仍应当作密码对待。

## 3. 安装

```bash
cd ~/dsh/mimotion
HOST=43.163.238.167 ./tools/cloud-cron/install.sh
```

脚本做五件事：传 token 到 `/etc/mimotion/token`（600）→ 装 `/usr/local/bin/mimotion-trigger.sh` →
**立刻试跑一次**（必须看到 `OK 已触发 shuabushu.yml @ master`）→ 写 crontab → 校验。

cron 行（服务器时区 = 北京时间）：

```
10 0,2,4,7,9,12,15,18,20,22 * * * REPO=CharlieChanX/mimotion WORKFLOW=shuabushu.yml /usr/local/bin/mimotion-trigger.sh >> /var/log/mimotion-cron.log 2>&1
```

## 4. 切换与验收

```bash
# 云上装好后，停掉本机那份，避免一天刷两遍
cd ~/dsh/mimotion && ./tools/install-launchd.sh uninstall

# 看云上日志（每次触发一行）
ssh 43.163.238.167 'tail -5 /var/log/mimotion-cron.log'

# 看 GitHub 侧是不是每次都被触发到
cd ~/dsh/mimotion && ./tools/audit-runs.sh 2
```

验收标准：`audit-runs.sh` 里 `workflow_dispatch` 每天 ≈ 10 次；每次 run 里 9 个账号 step 全绿。

## 5. 维护与回滚

- **PAT 过期**（1 年后，或手动吊销）：日志会出现 `ERROR 401 token 无效或已过期`；重新生成后覆盖
  `~/dsh/.mimotion-token`，再跑一次 `tools/cloud-cron/install.sh` 即可（幂等）。
- **换机器/换仓库**：`HOST=… REPO=… ./tools/cloud-cron/install.sh`。
- **彻底回滚**：`ssh 43.163.238.167 'crontab -l | grep -v mimotion-trigger | crontab -; rm -f /etc/mimotion/token /usr/local/bin/mimotion-trigger.sh'`，
  然后按需恢复本机 launchd：`./tools/install-launchd.sh install`。
- token 只存在服务器 `/etc/mimotion/token`（600, root）与本机 `~/dsh/.mimotion-token`（600）两处，日志里不打印 token。

## 6. 备选：cron-job.org

不想用这台服务器时，同一件事挂到 cron-job.org 也行：新建 10 个 job（或 1 个 job 设 10 个时间），
URL 用第 0 节那个接口，Method `POST`，Headers 加 `Authorization: Bearer <PAT>`、
`Accept: application/vnd.github+json`、`Content-Type: application/json`，Body `{"ref":"master"}`。
