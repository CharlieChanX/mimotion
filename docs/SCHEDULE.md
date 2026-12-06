# 为什么「每天只执行一次」，以及怎么把它弄回每天多次

> 结论先说：**不是 cron 写错了，是 GitHub 的 `schedule` 调度器在饿死这个仓库。**
> 每个 workflow 的定时器一天只被唤醒一次左右，而且被丢掉的触发点**不会补跑**。
> 想让次数稳定回到每天 10 次，只能加一个仓库外的定时器（见第 3 节）。

## 1. 证据

统计脚本：`./tools/audit-runs.sh 7`（走 Actions API，只读）。

### 1.1 设计值 vs 实际值

| 项 | 数值 |
| --- | --- |
| 合并前：`run.yml` + `run1~8.yml` 共 9 个文件，每个 10 个 UTC 整点 | **90 个触发点/天** |
| 实际（2026-12-01 ~ 12-03） | **8 次/天** ≈ 每个 workflow 1 次 |
| 实际（2026-11-24 ~ 11-29） | 16 ~ 28 次/天 ≈ 每个 workflow 2~3 次 |

覆盖率只有 9% 左右，而且**每个 workflow 的次数完全一样**（1/1/1…、2/2/2…、3/3/3…），
说明不是某个文件写错，而是调度器统一按「每个 workflow 只发一次」在处理。

### 1.2 触发时刻和 cron 对不上

2026-12-03 的 8 次 `schedule`（UTC）：

```
08:57 刷步数2 (cron 分钟 15)
09:07 刷步数1 (21)
09:14 刷步数3 (26)
09:18 刷步数4 (31)
09:21 刷步数5 (37)
09:23 刷步数6 (41)
09:24 刷步数7 (44)
09:29 刷步数8 (51)
```

- 小时全是 9 点，而 cron 里根本没有 9 点（`1,4,7,10,12,…`）→ 延迟了 1~2 小时；
- 顺序严格按 cron 分钟升序 → 这是**积压队列一次性冲刷**的样子，不是按 cron 逐点触发；
- 09:07 之后到当天 15:29 之间一条 `schedule` 都没有 → 丢掉的点没有补跑。

### 1.3 官方口径

GitHub 文档对 `schedule` 的说明（[Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows)）：

> The `schedule` event can be delayed during periods of high loads of GitHub Actions workflow runs.
> High load times include the start of every hour. **If the load is sufficiently high enough, some
> queued jobs may be dropped.** To decrease the chance of delay, schedule your workflow to run at a
> different time of the hour.

只承诺「可能延迟、可能丢」，**没有补跑机制** —— 所以「每天 10 次」的设计在调度器眼里
只是「一堆可能被丢的请求」，最后每个 workflow 就剩一次。

### 1.4 上游同样的症状

- 原作者仓库 `TonyJiangWJ/mimotion` 的 `run.yml` 已经从 6 个整点砍到 `'27 10,12,14 * * *'`，
  实际也是 1~2 次/天；
- issue [#237](https://github.com/TonyJiangWJ/mimotion/issues/237)：「早上会执行一次，后面都不会自动执行」；
- issue [#245](https://github.com/TonyJiangWJ/mimotion/issues/245)：作者直接建议
  「使用 github api 来触发吧，比如在线的 cron-job.org 或者自己本地搞个脚本」；
- issue [#132](https://github.com/TonyJiangWJ/mimotion/issues/132) / [#202](https://github.com/TonyJiangWJ/mimotion/issues/202)：
  都是「每天只执行一次 / 只跑两次」，作者回复「仔细读 README」——README 注意事项第 9 条写的就是
  「cron 的执行根据 github actions 的资源进行排队，并不是百分百按指定的时间进行运行」。

## 2. 顺手修掉的三个本仓库问题

这三个不是「只跑一次」的主因，但会让定时更难预测：

| # | 问题 | 位置 | 修法 |
| - | --- | --- | --- |
| 1 | `persist_execute_log ${{ github.event_name }}${{ vars.CRON_HOURS }}` 两个变量**粘成一个参数**，`$2` 永远为空 → `CRON_HOURS` 变量从来没生效（本仓库也确实没设该变量） | `cron.yml` | 加引号分开传：`persist_execute_log "${{ github.event_name }}" "${{ vars.CRON_HOURS }}"` |
| 2 | 9 个 workflow 每个跑完都触发 `Random Cron` → 一天最多 90 次改写 + 提交 + push（12-03 半天 34 次提交），推送冲突导致 `Random Cron` 的 `random cron` 步骤失败（12-02、12-03 各一次） | `cron.yml` | `workflows: ["刷步数"]`，只跟随主 workflow |

| 3 | 每次执行还会多打一条 `--allow-empty` 的 keepalive 提交，纯粹翻倍 | `cron.yml` | 删掉；`cron_change_time` 每次都会变，提交本来就有 |

复现问题 1（合并前）：

```bash
cp cron_convert.sh /tmp/x/ && cp .github/workflows/run.yml /tmp/x/.github/workflows/
cd /tmp/x && source cron_convert.sh
persist_execute_log workflow_run2,4,6     # 实际展开的样子：$1 吞掉了小时表
grep cron .github/workflows/run.yml       # 小时还是 1,4,7,… 没变成 2,4,6
persist_execute_log workflow_run 2,4,6    # 手工正确传两个参数才会生效
```

## 3. 三档方案

### 方案 A（本分支已做）：合并成 1 个 workflow

- `run.yml` + `run1~8.yml` → **`shuabushu.yml`**：一个 workflow、一个 job、9 个账号 step 顺序执行；
- 好处：触发点 90 → 10；一次命中就把 9 个账号全刷一遍；只推送一次 token，不再 9 个 workflow
  抢同一个 `encrypted_tokens.data`；外部触发只要调 **1 个** 接口；
- 代价：单批耗时从 ~2 分钟变成 ~10 分钟（都在 60 分钟超时内，公共仓库不占额度）。
- **注意**：这一步只能「减少浪费」，**不能**让 GitHub 多触发几次。要次数还是得靠方案 B/C。

### 方案 B（推荐，真正解决次数）：外部定时器触发

> 想搬到云上（不依赖这台 Mac）看 [CLOUD-CRON.md](CLOUD-CRON.md)：VPS / cron-job.org / Cloudflare 三种做法与安装命令。

**不需要 workflow 权限、不需要改仓库文件。** 现有 9 个 workflow 本来就带 `workflow_dispatch:`，
用 GitHub API 打它即可（`repo` 权限足够），本机已经装好：

```bash
./tools/install-launchd.sh status      # 看是否在跑 + 最近日志
./tools/install-launchd.sh install     # 重装/换时间
./tools/install-launchd.sh uninstall   # 不再需要时卸载
```

- 装出来的 LaunchAgent：`~/Library/LaunchAgents/com.mimotion.batch.plist`，
  每天本机时区 **00:10 / 02:10 / 04:10 / 07:10 / 09:10 / 12:10 / 15:10 / 18:10 / 20:10 / 22:10** 各跑一次；
- 每次执行 `tools/trigger-batch.sh`：依次触发 `run.yml` + `run1~8.yml`（每个间隔 45 秒），
  即 **一次批量 = 9 个账号全刷**；
- 日志：`~/Library/Logs/mimotion-batch.log`；
- 手动试跑：`launchctl kickstart -k gui/$(id -u)/com.mimotion.batch`；
- Mac 关机/休眠时不会跑，开机（或唤醒）后 launchd 会补跑一次；
- 观察期会看到较多 `Random Cron` 红叉：那是 9 个 workflow 跑完同时去改 cron.yml + push 互相顶掉，
  **不影响刷步数本身**；等 `shuabushu.yml` 合并版推上去就会消失。

也可以挂在别的地方（cron-job.org / 云函数 / 另一台服务器），按 UTC 整点调用一次下面的接口即可：

```
POST https://api.github.com/repos/CharlieChanX/mimotion/actions/workflows/shuabushu.yml/dispatches
Authorization: Bearer <token>
Body: {"ref":"master"}
```

或者更语义化的 `repository_dispatch`（同样一次搞定 9 个账号）：

```
POST https://api.github.com/repos/CharlieChanX/mimotion/dispatches
Body: {"event_type":"shuabushu"}
```

仓库里给了脚本：`GH_PAT=github_pat_xxx ./tools/external-cron.sh`

**cron-job.org 配置**（免费版 1 分钟精度足够）：

| 项 | 值 |
| --- | --- |
| 类型 | 自定义 / Custom |
| URL | `https://api.github.com/repos/CharlieChanX/mimotion/actions/workflows/shuabushu.yml/dispatches` |
| 方法 | POST |
| Headers | `Authorization: Bearer <token>`、`Accept: application/vnd.github+json`、`Content-Type: application/json` |
| Body | `{"ref":"master"}` |
| 计划 | 每天 10 次，UTC `01,04,07,10,12,14,16,18,20,23` 点的 `:22`（= 北京时间 9,12,15,18,20,22,0,2,4,7 点） |

token 用 fine-grained：`Repository access` 只勾这个仓库，权限只给 `Actions: Read and write`。
**不要**用 PAT 明文存到公开的地方；丢了就重建。

### 方案 C：只用 `workflow_dispatch`（网页/手机手动）

`Actions → 刷步数 → Run workflow`。适合临时补刷，不是长期方案。

## 4. 验收

```bash
./tools/audit-runs.sh 3        # 看每天 schedule / workflow_dispatch 的次数
```

- 只看 GitHub 自己的定时：合并后 1 个 workflow × 10 个整点，如果调度器还是只给 1 次，
  说明确实被饿死 —— 此时上方案 B，`workflow_dispatch` 的次数应该稳定在 10 次/天；
- 每次 `刷步数` 运行里应该有 9 个账号 step 全部执行（`continue-on-error` 不会因为一个账号失败就中断）。

## 5. 回滚

```bash
git checkout master -- .github/workflows/ cron_convert.sh
```

远端没被改过（本分支只在本地），随时可以 `git switch master` 回到原状。
