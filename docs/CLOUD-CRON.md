# 让定时在云上跑

现在的默认方案是 **GitHub 自己接链**：不依赖这台 Mac，也不需要新建 token。

## 0. 默认：GitHub 自接链（已在跑）

GitHub 的 `schedule` 每天只给这个仓库 1~3 次、丢单不补跑（见 [SCHEDULE.md](SCHEDULE.md)），
所以在仓库里加了一条链：

```
刷步数(4 批/天) ──跑完──> chain job 算出下一批时间 ──> 定时中转(relay.yml)
                                                        │ 睡到点
                                                        └─> 派发下一批刷步数
```

- **时间点**：UTC `01:10 / 06:10 / 11:10 / 14:10` = 北京时间 `09:10 / 14:10 / 19:10 / 22:10`
- **凭据**：`GITHUB_TOKEN` + `permissions: actions: write` 就能派发，**不需要额外 PAT**
  （GitHub 文档明确：`workflow_dispatch` / `repository_dispatch` 是 `GITHUB_TOKEN` 可以触发创建运行的例外）
- **跨夜**：22:10 到次日 09:10 有 11 小时，单个 job 最多 6 小时，所以中转每 5 小时续一跳（夜里 2~3 个中转 run）
- **兜底**：`shuabushu.yml` 里**故意不放** `schedule`（会和链重复触发、互相繁殖）。看护交给 `watchdog.yml`：
  每天 UTC 01:10 数一眼「最近 20 小时刷步数运行次数」，少于 3 次才派发一批把链接回去，正常时不干预
- **观察**：

```bash
cd ~/dsh/mimotion
./tools/audit-runs.sh 2                                            # 每天应有 4 批 workflow_dispatch
gh run list -R CharlieChanX/mimotion --workflow relay.yml --limit 5   # 中转是否在跑
gh run list -R CharlieChanX/mimotion --workflow watchdog.yml --limit 3 # 看护有没有误触发
```

已知代价：夜里中转要占一个 runner 睡 5~11 小时（公共仓库不计费，但确实占着一个并行槽）。
介意的话用下面的备选方案，它用服务器上的 cron，完全不占 Actions 额度。

## 1. 备选 A：自己的 VPS（**未采用**，仅留档）

> 现状：采用第 0 节的 GitHub 自接链，**不用 VPS**。我在 `43.163.238.167` 上做的临时准备（`/usr/local/bin/mimotion-trigger.sh`、`/etc/mimotion`）已清理，crontab 也没有写入过。
> 下面步骤留档，将来想改用服务器再照做即可。

1. 建一个最小权限 fine-grained PAT：<https://github.com/settings/personal-access-tokens/new>
   - Repository access：Only select repositories → 只勾 `CharlieChanX/mimotion`
   - Permissions：`Actions` = **Read and write**（`Metadata` 自动带），其它 No access
   - Expiration：1 year
2. 存到本机（别贴聊天里）：

```bash
printf '%s' 'github_pat_xxx' > ~/dsh/.mimotion-token
chmod 600 ~/dsh/.mimotion-token
```

3. 安装：

```bash
cd ~/dsh/mimotion
HOST=43.163.238.167 ./tools/cloud-cron/install.sh
```

脚本会传 token（`/etc/mimotion/token`，600）→ 装脚本 → **立刻试跑** → 写 crontab → 校验。
cron 行（服务器时区 = 北京时间）：

```
10 9,14,19,22 * * * REPO=CharlieChanX/mimotion WORKFLOW=shuabushu.yml /usr/local/bin/mimotion-trigger.sh >> /var/log/mimotion-cron.log 2>&1
```

装了 VPS 之后建议把 GitHub 自接链停掉，避免一天跑两遍：把 `shuabushu.yml` 里的 `chain` job 注释掉即可
（或者把 `cron` 恢复成原来的 4 个整点、删掉 `chain` 与 `relay.yml`）。

## 2. 备选 B：cron-job.org

同一件事挂到 cron-job.org：新建 4 个时间点，URL 用

```
POST https://api.github.com/repos/CharlieChanX/mimotion/actions/workflows/shuabushu.yml/dispatches
Authorization: Bearer <PAT>
Body: {"ref":"master"}
```

需要的是同一个 PAT；token 存在第三方服务里。

## 3. 维护

- **PAT 过期**（只有备选方案需要）：日志出现 `ERROR 401`，重新生成后覆盖 `~/dsh/.mimotion-token` 再跑一次 `install.sh`（幂等）。
- **回滚到本机**：`./tools/install-launchd.sh install`（脚本仍在，plist 时间同样可以改）。
- **停掉云端链**：注释 `shuabushu.yml` 的 `chain` job 与 `schedule`，或把 `relay.yml` 删掉。
