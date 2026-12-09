#!/bin/zsh
# duoyu/cron/run.zsh：本机定时任务的唯一入口，crontab 只有一条心跳调用它。
#
# 为什么这样拆：crontab 里只保留"什么时候来敲门"，"这一次要不要真的干活"全部由任务脚本
# 自己声明（间隔 / 时区内的每天某个时刻），所以加任务不用再碰 crontab，也不用处理 cron
# 的 % 转义和引号嵌套。
#
# 用法
#   run.zsh               正常跑一轮：逐个检查任务，该跑的跑
#   run.zsh --list        列出任务和当前的到期状态，不执行
#   run.zsh --dry-run     说明会跑什么，不执行
#   run.zsh --only magpie [--force]   只跑指定任务；--force 忽略到期判断
#
# 加一个任务 = 在 cron/tasks/ 下新建一个 .zsh，声明 DUOYU_TASK_* 并定义 duoyu_task_run。
#
# 约定
# 日志：~/cron 下的 <北京日期>/<任务名>.log，两个任务统一用北京日期，不再一半本机一半北京。
# 环境：只 source ~/.zshrc 一处，PATH 不在本脚本里另写一份。
#   - 状态：<日志根>/.state/ 下记录每个任务上次运行时间，决定是否到期。
#   - 并发：全局目录锁，上一轮没跑完就直接跳过，不会叠跑。
#   - 失败：任务非零退出只记日志，不影响其他任务，整轮最后以非零退出码收尾。

emulate -L zsh

typeset -g DUOYU_HOME=${DUOYU_HOME:-$HOME/.config/duoyu}
typeset -g TZ_CN=Asia/Shanghai
typeset -g LOG_ROOT=${DUOYU_LOG_ROOT:-$HOME/.cron}
typeset -g STATE_DIR=$LOG_ROOT/.state
typeset -g TASKS_DIR=$DUOYU_HOME/cron/tasks
typeset -g LOCK_MAX_AGE=10800        # 锁超过 3 小时视为残留

[[ -r ${ZDOTDIR:-$HOME}/.zshrc ]] || { print -u2 -r -- "ERROR: missing ${ZDOTDIR:-$HOME}/.zshrc"; exit 1 }
source ${ZDOTDIR:-$HOME}/.zshrc

# 本机私有变量（主机清单、凭据等）放 $DUOYU_HOME/.env，不同步到仓库；没有就跳过。
[[ -r $DUOYU_HOME/.env ]] && source $DUOYU_HOME/.env

# ---------------------------------------------------------------- 小工具

# 全部按北京时间，避免一台机器两个日期。
_cn_date()  { TZ=$TZ_CN date +%F }
_cn_stamp() { TZ=$TZ_CN date '+%F %T' }
_err()      { print -u2 -r -- "ERROR: $*" }

# 调度器自身的问题（任务文件加载失败等）记到这里，任务输出各走各的日志。
_run_log() {
  local dir=$LOG_ROOT/$(_cn_date)
  mkdir -p $dir && print -r -- "[$(_cn_stamp)] $*" >> $dir/run.log
}

# ---------------------------------------------------------------- 锁

_lock_acquire() {
  mkdir -p $STATE_DIR || return 1
  local lock=$STATE_DIR/lock.d pid age now
  if mkdir $lock 2>/dev/null; then
    print -r -- $$ > $lock/pid
    return 0
  fi
  pid=$(cat $lock/pid 2>/dev/null)
  now=$(date +%s)
  age=$(( now - $(stat -f %m $lock 2>/dev/null || print 0) ))
  if [[ -n $pid ]] && kill -0 $pid 2>/dev/null && (( age < LOCK_MAX_AGE )); then
    return 1
  fi
  _err "removing stale lock (pid=${pid:-unknown}, age=${age}s)"
  rm -rf $lock
  mkdir $lock 2>/dev/null || return 1
  print -r -- $$ > $lock/pid
}

_lock_release() {
  local lock=$STATE_DIR/lock.d
  [[ $(cat $lock/pid 2>/dev/null) == $$ ]] && rm -rf $lock
}

# ---------------------------------------------------------------- 到期判断

# 状态文件一行："<上次运行 epoch> <上次运行时的北京日期>"
_state_last_epoch() { local s; s=$(cat $STATE_DIR/$1 2>/dev/null) || return 1; print -r -- ${s%% *} }
_state_last_date()  { local s; s=$(cat $STATE_DIR/$1 2>/dev/null) || return 1; print -r -- ${s#* } }

# 依赖已 source 的任务变量：DUOYU_TASK_AT 或 DUOYU_TASK_EVERY。
#   DUOYU_TASK_EVERY=120                 距上次运行满 120 分钟就跑（错过会补跑）
#   DUOYU_TASK_AT="08:00 Asia/Shanghai"  该时区每天到点后跑一次，当天只跑一次
_task_due() {
  local name=$1 now last
  now=$(date +%s)

  if [[ -n $DUOYU_TASK_AT ]]; then
    local hhmm=${DUOYU_TASK_AT%% *} tz=${DUOYU_TASK_AT#* }
    [[ $tz == $DUOYU_TASK_AT ]] && tz=$TZ_CN
    last=$(_state_last_date $name)
    [[ $last == $(TZ=$tz date +%F) ]] && return 1
    (( 10#$(TZ=$tz date +%H%M) >= 10#${hhmm//:/} ))
  else
    local every=${DUOYU_TASK_EVERY:-60}
    last=$(_state_last_epoch $name)
    (( now - ${last:-0} >= every * 60 ))
  fi
}

_state_mark() {
  print -r -- "$(date +%s) $(_cn_date)" > $STATE_DIR/$1
}

# ---------------------------------------------------------------- 执行

# 每个任务在独立子 shell 里 source + 执行，变量和函数互不污染。
_run_one() {
  local file=$1 mode=$2 force=$3
  local name=${${file:t}%.zsh}

  (
    source $file || { _run_log "cannot load task $name"; exit 1 }

    # 任务声明校验：必须定义执行函数，且声明了触发方式
    if (( ! $+functions[duoyu_task_run] )); then
      _run_log "task $name has no duoyu_task_run()"
      exit 1
    fi
    if [[ -z $DUOYU_TASK_AT && -z $DUOYU_TASK_EVERY ]]; then
      _run_log "task $name declares neither DUOYU_TASK_AT nor DUOYU_TASK_EVERY"
      exit 1
    fi

    local due=1
    _task_due $name && due=0

    if [[ $mode == list ]]; then
      local when=${DUOYU_TASK_AT:-每 ${DUOYU_TASK_EVERY:-60} 分钟}
      print -r -- "${(r:10:)name}  $([[ $due == 0 ]] && print 到期 || print 未到期)  $when  ${DUOYU_TASK_DESC}"
      exit 0
    fi

    if (( due )) && [[ $force != 1 ]]; then
      [[ $mode == dry-run ]] && print -r -- "$name: 未到期，跳过"
      exit 0
    fi

    if [[ $mode == dry-run ]]; then
      print -r -- "$name: 会执行 -> $LOG_ROOT/$(_cn_date)/$name.log"
      exit 0
    fi

    local log=$LOG_ROOT/$(_cn_date)/$name.log rc=0
    mkdir -p ${log:h}
    print -r -- "$name: 开始 ($(_cn_stamp)) 日志 $log"
    {
      print -r -- "===== [$(_cn_stamp)] $name start"
      duoyu_task_run
      rc=$?
      print -r -- "===== [$(_cn_stamp)] $name end rc=$rc"
    } >> $log 2>&1

    if (( rc == 0 )); then
      _state_mark $name
    else
      _err "$name failed (rc=$rc); see $log"
    fi
    exit $rc
  )
}

# ---------------------------------------------------------------- 主流程

usage() {
  print -r -- "用法: run.zsh [--list | --dry-run | --only <任务> [--force]]"
  print -r -- "  --list     列出任务和到期状态"
  print -r -- "  --dry-run  说明会跑什么，不执行"
  print -r -- "  --only X   只跑任务 X，配合 --force 忽略到期判断"
}

main() {
  local mode=run only='' force=0 arg
  while (( $# )); do
    arg=$1
    case $arg in
      --list)    mode=list ;;
      --dry-run) mode=dry-run ;;
      --only)    shift; only=${1:-} ;;
      --force)   force=1 ;;
      -h|--help) usage; return 0 ;;
      *)         _err "unknown argument: $arg"; usage; return 2 ;;
    esac
    shift
  done

  local -a files
  files=($TASKS_DIR/*.zsh(N))
  if (( ! ${#files} )); then
    _err "no tasks found in $TASKS_DIR"
    return 1
  fi

  if (( mode == run )); then
    if ! _lock_acquire; then
      _run_log "previous tick still running, skip"
      return 0
    fi
    trap '_lock_release' EXIT INT TERM
    mkdir -p $STATE_DIR && date +%s > $STATE_DIR/tick
  fi

  local file failed=0
  for file in $files; do
    [[ -n $only && ${${file:t}%.zsh} != $only ]] && continue
    _run_one $file $mode $force || failed=1
  done

  return $failed
}

main "$@"
