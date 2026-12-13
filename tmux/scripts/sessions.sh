#!/usr/bin/env bash
set -u

backup_file="$HOME/.tmux/.tmp/backup_tmux_sessions"
own_pane="${TMUX_PANE:-}"

require_server() {
  if ! tmux list-sessions >/dev/null 2>&1; then
    printf 'ERROR: no tmux server is running\n' >&2
    exit 1
  fi
}

is_nvim() {
  [ "$1" = "nvim" ]
}

active_panes() {
  tmux list-panes -a -F \
    '#{?pane_active,#{pane_id} #{pane_current_command},}'
}

shell_panes() {
  local panes pane program
  panes="$(active_panes)"

  while read -r pane program; do
    if [ -n "$pane" ] && [ "$pane" != "$own_pane" ] && ! is_nvim "$program"; then
      printf '%s\n' "$pane"
    fi
  done <<<"$panes"
}

nvim_panes() {
  local panes pane program
  panes="$(active_panes)"

  while read -r pane program; do
    if is_nvim "$program"; then
      printf '%s\n' "$pane"
    fi
  done <<<"$panes"
}

send_to_panes() {
  local panes="$1" pane count=0
  shift

  while IFS= read -r pane; do
    if [ -n "$pane" ]; then
      tmux send-keys -t "$pane" "$@"
      count=$((count + 1))
    fi
  done <<<"$panes"

  printf 'OK: sent to %s panes\n' "$count"
}

clear_panes() {
  local panes
  require_server
  panes="$(shell_panes)"
  send_to_panes "$panes" C-c Enter C-l
}

reload_shell() {
  local panes shell
  require_server
  panes="$(shell_panes)"
  shell="$(tmux show-options -gv default-shell)"
  send_to_panes "$panes" C-c Enter C-l "exec $shell" Enter C-l

  if [ -n "$own_pane" ]; then
    printf 'NOTE: this pane was skipped; run: exec %s\n' "$shell"
  fi
}

quit_nvim() {
  local panes
  require_server
  panes="$(nvim_panes)"
  send_to_panes "$panes" ':q!' Enter C-l
}

backup_sessions() {
  local windows count
  require_server
  windows="$(tmux list-windows -a -F \
    '#{session_name}:#{window_index}=#{pane_current_path}')"
  count="$(grep -c '' <<<"$windows")"

  mkdir -p "${backup_file%/*}"
  printf '%s\n' "$windows" >"$backup_file"
  printf 'OK: saved %s windows to %s\n' "$count" "$backup_file"
}

has_window() {
  local indexes
  indexes="$(tmux list-windows -t "=$1" -F '#{window_index}')" || return 1
  grep -qx "$2" <<<"$indexes"
}

create_session() {
  local session="$1" index="$2" path="$3" created
  created="$(tmux new-session -d -P -F '#{window_index}' -s "$session" \
    -c "$path")" || return 1

  if [ "$created" != "$index" ]; then
    tmux move-window -s "=$session:$created" -t "=$session:$index"
  fi
}

change_directory() {
  local target="$1" path="$2" active pane program quoted
  active="$(tmux display-message -p -t "$target" \
    '#{pane_id} #{pane_current_command}')" || return 1
  read -r pane program <<<"$active"

  if [ "$pane" = "$own_pane" ] || is_nvim "$program"; then
    return 0
  fi

  printf -v quoted '%q' "$path"
  tmux send-keys -t "$pane" "cd $quoted" Enter C-l
}

restore_window() {
  local session="$1" index="$2" path="$3"

  if ! tmux has-session -t "=$session" 2>/dev/null; then
    create_session "$session" "$index" "$path"
  elif ! has_window "$session" "$index"; then
    tmux new-window -d -t "=$session:$index" -c "$path"
  else
    change_directory "=$session:$index" "$path"
  fi
}

restore_sessions() {
  local line window count=0 failed=0

  if [ ! -f "$backup_file" ]; then
    printf 'ERROR: no backup at %s\n  fix: zzd tmux backup\n' \
      "$backup_file" >&2
    exit 1
  fi

  while IFS= read -r line <&3; do
    window="${line%%=*}"

    if restore_window "${window%:*}" "${window##*:}" "${line#*=}"; then
      count=$((count + 1))
    else
      printf 'ERROR: could not restore %s\n' "$window" >&2
      failed=1
    fi
  done 3<"$backup_file"

  printf 'OK: restored %s windows from %s\n' "$count" "$backup_file"

  return "$failed"
}

case "${1:-}" in
  clear) clear_panes ;;
  reload-shell) reload_shell ;;
  quit-nvim) quit_nvim ;;
  backup) backup_sessions ;;
  restore) restore_sessions ;;
  *)
    printf 'usage: zzd tmux <clear|reload-shell|quit-nvim|backup|restore>\n' >&2
    exit 2
    ;;
esac
