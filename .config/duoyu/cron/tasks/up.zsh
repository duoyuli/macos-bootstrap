# up：每天北京时间 08:00 跑一次一键升级。
#
# 只是薄封装：真正的升级逻辑在 ~/.config/duoyu/bin/up，手工执行和定时执行是同一份代码。
# 时区判断由 run.zsh 的 DUOYU_TASK_AT 负责，这里不再写 date 比较。

DUOYU_TASK_DESC="一键升级 coding agent / Homebrew / npm 全局包"
DUOYU_TASK_AT="08:00 Asia/Shanghai"

duoyu_task_run() {
  ${DUOYU_HOME:-$HOME/.config/duoyu}/bin/up
}
