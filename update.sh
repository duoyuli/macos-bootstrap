#!/usr/bin/env bash
# ==============================================================================
# update.sh: 一键将系统中的最新配置同步回当前备份目录（直接覆盖）
#            同步完成后，若内容有变化，自动提交并推送到 origin。
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 同步清单：系统路径 -> 备份目录相对路径
# 文件按内容覆盖；目录按镜像处理（先删后拷，本机删掉的文件不会留在备份里）
declare -a SYNC_ITEMS=(
  "$HOME/.zshrc:.zshrc"
  "$HOME/.npmrc:.npmrc"
  "$HOME/.tmux.conf:.tmux.conf"
  "$HOME/.config/duoyu:.config/duoyu"
  "$HOME/.config/sheldon/plugins.toml:.config/sheldon/plugins.toml"
  "$HOME/.config/starship.toml:.config/starship.toml"
)

info()    { printf "\033[34m[INFO]\033[0m %s\n" "$*"; }
success() { printf "\033[32m[OK]\033[0m %s\n" "$*"; }
warn()    { printf "\033[33m[WARN]\033[0m %s\n" "$*"; }

info "开始从本机同步最新配置到当前目录..."

# 记录实际发生变化的相对路径，用于后面的 git 提交
declare -a CHANGED=()

for item in "${SYNC_ITEMS[@]}"; do
  src="${item%%:*}"
  dst_rel="${item#*:}"
  dst="$SCRIPT_DIR/$dst_rel"

  if [[ -d "$src" ]]; then
    if [[ "$dst" != "$SCRIPT_DIR"/* ]]; then
      warn "备份路径不在仓库内，跳过: $dst"
      continue
    fi
    if [[ -d "$dst" ]] && diff -r -q "$src" "$dst" >/dev/null 2>&1; then
      printf "  \033[90m- %-32s (无变化)\033[0m\n" "$dst_rel/"
    else
      rm -rf "$dst"
      mkdir -p "$(dirname "$dst")"
      cp -R -p "$src" "$dst"
      CHANGED+=("$dst_rel")
      printf "  \033[32m✔ %-32s (已同步更新)\033[0m\n" "$dst_rel/"
    fi
  elif [[ -f "$src" ]]; then
    mkdir -p "$(dirname "$dst")"
    if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
      printf "  \033[90m- %-32s (无变化)\033[0m\n" "$dst_rel"
    else
      cp -p "$src" "$dst"
      CHANGED+=("$dst_rel")
      printf "  \033[32m✔ %-32s (已同步更新)\033[0m\n" "$dst_rel"
    fi
  else
    warn "本机文件不存在，跳过: $src"
  fi
done

echo ""
success "所有配置已同步更新到当前目录！"

# ------------------------------------------------------------------------------
# 自动提交并推送
# ------------------------------------------------------------------------------
if ! git -C "$SCRIPT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  warn "当前目录不是 git 仓库，跳过提交与推送"
  exit 0
fi

if [[ ${#CHANGED[@]} -eq 0 ]]; then
  success "没有文件变化，跳过提交与推送"
  exit 0
fi

info "提交并推送变更到 origin..."
# 只提交本次同步过的文件，避免把其他未完成的改动一起带上
git -C "$SCRIPT_DIR" add -- "${CHANGED[@]}"

if git -C "$SCRIPT_DIR" diff --cached --quiet; then
  success "暂存区无实际变化，跳过提交"
  exit 0
fi

git -C "$SCRIPT_DIR" commit -m "chore: 同步本机配置 $(date '+%Y-%m-%d %H:%M')

Co-Authored-By: Claude Code <noreply@anthropic.com>" || { warn "提交失败，未推送"; exit 1; }

if ! git -C "$SCRIPT_DIR" push origin HEAD; then
  warn "推送失败，请检查网络或先手动 git pull --rebase"
  exit 1
fi

success "已提交并推送到 origin"
