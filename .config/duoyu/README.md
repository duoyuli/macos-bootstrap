# duoyu

本机定制脚本的存放位置。目前有两个东西：`up`（一键升级）和 `cron`（定时任务）。

```
~/.config/duoyu/
├── .env                # 本机私有变量（主机清单等），不进仓库
├── bin/up              # 一键升级，独立可执行（在 PATH 上，直接敲 up）
└── cron/
    ├── run.zsh         # 定时任务唯一入口，crontab 只有一条心跳调它
    └── tasks/*.zsh     # 一个任务一个文件，各自声明"什么时候该跑"
```

环境变量（PATH 等）只有 `~/.zshrc` 一份，脚本启动时 source 它，不另建一套。
主机清单、凭据等敏感信息放 `.env`（zsh 语法），`run.zsh` 在运行任务前自动 source；
`update.sh` 同步时会跳过它，所以不会出现在 GitHub 仓库里。

## 加一个定时任务

在 `cron/tasks/` 下新建 `<名字>.zsh`，声明触发方式并定义 `duoyu_task_run`：

```zsh
DUOYU_TASK_DESC="一句话说明"
DUOYU_TASK_EVERY=120                  # 间隔式：距上次运行满 120 分钟就跑
# DUOYU_TASK_AT="08:00 Asia/Shanghai" # 或按点式：该时区每天到点跑一次

duoyu_task_run() {
  # 干活；返回非零算失败
}
```

不用改 crontab，不用管 `%` 转义。日志自动写到 `~/.cron/<北京日期>/<名字>.log`。

## 排查

```bash
~/.config/duoyu/cron/run.zsh --list              # 任务列表 + 是否到期
~/.config/duoyu/cron/run.zsh --dry-run           # 这一轮会跑什么
~/.config/duoyu/cron/run.zsh --only up --force   # 立刻跑某个任务
cat ~/.cron/.state/tick                          # 上一次心跳时间（epoch）
```

- 心跳正常但任务没跑：看 `--list` 的到期状态，状态存在 `~/.cron/.state/<名字>`。
- 任务失败不会更新状态，下一轮会重试；失败原因看该任务日志末尾的 `rc=`。
- 心跳没更新：`~/.cron/<北京日期>/run.log` 里会记锁冲突或任务文件加载失败。
- macOS 上 cron 需要「完全磁盘访问权限」，否则任务静默失败。
