# magpie：每小时检查远程服务器的 magpie 容器镜像，有更新才重建容器并清理旧镜像。
#
# 远端命令通过 stdin 传过去（bash -s），避免在 ssh 参数里套多层引号和 $ 转义。
# SSH 用 BatchMode：cron 下没有终端，任何交互式提问都必须直接失败而不是挂住。

: ${DUOYU_MAGPIE_HOST:=ec2-user@3.14.245.67}
: ${DUOYU_MAGPIE_DIR:=/opt/magpie}
: ${DUOYU_MAGPIE_IMAGE:=ghcr.io/yetone/magpie:latest}

DUOYU_TASK_DESC="检查远程 magpie 镜像，有更新才重启"
DUOYU_TASK_EVERY=120   # 分钟

duoyu_task_run() {
  local host=${DUOYU_MAGPIE_HOST:-ec2-user@3.14.245.67}

  print -r -- "[$(date '+%F %T')] checking remote magpie on $host"
  ssh -o BatchMode=yes -o ConnectTimeout=20 "$host" 'bash -s' <<REMOTE
set -eu
cd ${DUOYU_MAGPIE_DIR:-/opt/magpie}

current=\$(docker inspect --format '{{.Image}}' magpie 2>/dev/null || true)
docker compose pull -q magpie
newer=\$(docker inspect --format '{{.Id}}' ${DUOYU_MAGPIE_IMAGE:-ghcr.io/yetone/magpie:latest} 2>/dev/null || true)

if [ "\$current" != "\$newer" ]; then
  echo "[\$(date)] image changed, updating remote magpie..."
  docker compose up -d magpie
  docker image prune -f
else
  echo "[\$(date)] remote magpie is up to date"
fi
REMOTE
}
