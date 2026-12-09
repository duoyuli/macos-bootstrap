# macos-bootstrap-sync：每天北京时间 22:00 把本机配置同步回 macos-bootstrap 仓库并推送。
#
# 只是薄封装：真正的"同步 → 提交 → 推送"逻辑在仓库的 update.sh 里，
# 手工执行 ./update.sh 和定时执行是同一份代码。
# 仓库路径可用 DUOYU_BOOTSTRAP_DIR 覆盖，默认 ~/Data/ops/macos-bootstrap。

: ${DUOYU_BOOTSTRAP_DIR:=$HOME/Data/ops/macos-bootstrap}

DUOYU_TASK_DESC="同步本机配置回 macos-bootstrap 仓库并推送"
DUOYU_TASK_AT="22:00 Asia/Shanghai"

duoyu_task_run() {
  local repo=${DUOYU_BOOTSTRAP_DIR:-$HOME/Data/ops/macos-bootstrap}
  local script=$repo/update.sh

  if [[ ! -f $script ]]; then
    print -u2 -r -- "bootstrap repo not found: $repo (missing update.sh)"
    return 1
  fi

  # cron 下没有终端：git 一律不允许弹出凭据提示或 SSH 提问，宁可失败也不要挂住。
  export GIT_TERMINAL_PROMPT=0
  export GIT_ASKPASS=/usr/bin/false
  export GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=20'

  print -r -- "[$(date '+%F %T')] syncing $repo"
  if [[ -x $script ]]; then
    "$script"
  else
    bash "$script"
  fi
}
