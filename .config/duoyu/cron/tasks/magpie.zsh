# magpie：每两小时检查多台远程服务器的 magpie 镜像，有更新才重建容器并清理旧镜像。
#
# 主机清单含公网地址，属于本机敏感信息，放在 ~/.config/duoyu/.env 的
# DUOYU_MAGPIE_HOSTS 里（由 cron/run.zsh 在任务运行前 source，不同步到仓库）。格式为一台一行：
#   ssh 目标|部署目录|docker 命令前缀(可空)
# 镜像名不写死：从远端的 compose 配置里取（docker compose config --images），
# 这样走官方源还是 dockerproxy 镜像源都跟远端 compose.yaml 保持一致。
# 需要 sudo 的机器在第三段写 "sudo -n"（cron 下没有 tty，必须 -n，否则会卡在输密码）。
#
# 远端命令通过 stdin 传过去（bash -s -- 参数），避免在 ssh 参数里套多层引号和 $ 转义。
# SSH 用 BatchMode：cron 下没有终端，任何交互式提问都必须直接失败而不是挂住。

DUOYU_TASK_DESC="检查多台远程 magpie 镜像，有更新才重启"
DUOYU_TASK_EVERY=120   # 分钟

duoyu_task_run() {
  local entry host dir dk failed=0

  if (( ! ${#DUOYU_MAGPIE_HOSTS} )); then
    print -u2 -r -- "DUOYU_MAGPIE_HOSTS is empty; define it in ${DUOYU_HOME:-$HOME/.config/duoyu}/.env"
    return 1
  fi

  for entry in $DUOYU_MAGPIE_HOSTS; do
    host=${entry%%|*}
    entry=${entry#*|}
    dir=${entry%%|*}
    dk=${entry#*|}

    print -r -- "[$(date '+%F %T')] checking remote magpie on $host ($dir)"
    ssh -o BatchMode=yes -o ConnectTimeout=20 "$host" "bash -s -- ${(q)dir} ${(q)dk}" <<'REMOTE'
set -eu
dir=$1
dk=${2:-}

ref=$($dk docker compose --project-directory "$dir" config --images 2>/dev/null | head -n1 || true)
if [ -z "$ref" ]; then
  echo "!! cannot determine magpie image in $dir" >&2
  exit 1
fi

current=$($dk docker inspect --format '{{.Image}}' magpie 2>/dev/null || true)
echo "==> image: $ref"
timeout 300 $dk docker compose --project-directory "$dir" pull -q magpie

newer=$($dk docker inspect --format '{{.Id}}' "$ref" 2>/dev/null || true)
if [ -z "$newer" ]; then
  echo "!! image $ref missing after pull" >&2
  exit 1
fi

if [ "$current" != "$newer" ]; then
  echo "==> image changed, recreating magpie"
  $dk docker compose --project-directory "$dir" up -d magpie
  $dk docker image prune -f
else
  echo "==> magpie is up to date"
fi
REMOTE

    if (( $? != 0 )); then
      print -u2 -r -- "magpie update failed on $host"
      failed=1
    fi
  done

  return $failed
}
