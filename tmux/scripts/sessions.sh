#!/usr/bin/env bash
set -u

backup_file="$HOME/.tmux/.tmp/backup_tmux_sessions"
own_pane="${TMUX_PANE:-}"
name_separator="/./"

require_server() {
  if ! tmux list-sessions >/dev/null 2>&1; then
    printf 'ERROR: no tmux server is running\n' >&2
    exit 1
  fi
}

require_ps() {
  if ! command -v ps >/dev/null 2>&1; then
    printf 'ERROR: ps is not installed\n  fix: zzd apply packages\n' >&2
    exit 1
  fi
}

is_nvim() {
  [ "$1" = "nvim" ]
}

is_at_prompt() {
  local pid="$1" program="$2" foreground

  case "$program" in
    sh | bash | dash | fish | ksh | zsh) ;;
    *) return 1 ;;
  esac

  foreground="$(ps -o tpgid= -p "$pid")" || return 1
  [ "${foreground//[[:space:]]/}" = "$pid" ]
}

active_panes() {
  tmux list-panes -a -F \
    '#{?pane_active,#{pane_id} #{pane_pid} #{pane_current_command},}'
}

idle_panes() {
  local panes pane pid program
  panes="$(active_panes)"

  while read -r pane pid program; do
    if [ -n "$pane" ] && [ "$pane" != "$own_pane" ] &&
      is_at_prompt "$pid" "$program"; then
      printf '%s\n' "$pane"
    fi
  done <<<"$panes"
}

nvim_panes() {
  local panes pane program
  panes="$(active_panes)"

  while read -r pane _ program; do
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
  require_ps
  require_server
  panes="$(idle_panes)"
  send_to_panes "$panes" C-c Enter C-l
}

reload_shell() {
  local panes shell
  require_ps
  require_server
  panes="$(idle_panes)"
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
  windows="$(tmux list-windows -a -F "#{session_name}:#{window_index}=\
#{pane_current_path}#{?automatic-rename,,$name_separator#{window_name}}")"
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
  local target="$1" path="$2" active pane pid program quoted
  active="$(tmux display-message -p -t "$target" \
    '#{pane_id} #{pane_pid} #{pane_current_command}')" || return 1
  read -r pane pid program <<<"$active"

  if [ "$pane" = "$own_pane" ] || ! is_at_prompt "$pid" "$program"; then
    return 0
  fi

  printf -v quoted '%q' "$path"
  tmux send-keys -t "$pane" "cd $quoted" Enter C-l
}

restore_window() {
  local session="$1" index="$2" path="$3" name="$4"

  if ! tmux has-session -t "=$session" 2>/dev/null; then
    create_session "$session" "$index" "$path" || return 1
  elif ! has_window "$session" "$index"; then
    tmux new-window -d -t "=$session:$index" -c "$path" || return 1
  else
    change_directory "=$session:$index" "$path" || return 1
  fi

  if [ -n "$name" ]; then
    tmux rename-window -t "=$session:$index" "$name"
  fi
}

restore_sessions() {
  local line window path name count=0 failed=0
  require_ps

  if [ ! -f "$backup_file" ]; then
    printf 'ERROR: no backup at %s\n  fix: zzd tmux backup\n' \
      "$backup_file" >&2
    exit 1
  fi

  while IFS= read -r line <&3; do
    window="${line%%=*}"
    path="${line#*=}"
    name=""

    case "$path" in
      *"$name_separator"*)
        name="${path#*"$name_separator"}"
        path="${path%%"$name_separator"*}"
        ;;
      *) ;;
    esac

    if restore_window "${window%:*}" "${window##*:}" "$path" "$name"; then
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
    printf 'usage: zzd tmux <%s>\n' \
      "clear|reload-shell|quit-nvim|backup|restore|new-session|kill-session|config" >&2
    exit 2
    ;;
esac
