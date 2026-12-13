#!/usr/bin/env bats

setup() {
  load helpers
  zzd_test_setup
  SESSIONS="$ZZD_ROOT/zzd/bin/zzd"
  BACKUP="$HOME/.tmux/.tmp/backup_tmux_sessions"
  TMUX_TMPDIR="$(mktemp -d /tmp/zzd-tmux.XXXXXX)"
  export TMUX_TMPDIR
  unset TMUX TMUX_PANE
  ONE="$BATS_TEST_TMPDIR/first dir"
  TWO="$BATS_TEST_TMPDIR/second"
  mkdir -p "$ONE" "$TWO"
}

teardown() {
  tmux kill-server 2>/dev/null || true
  rm -rf "$TMUX_TMPDIR"
}

start_server() {
  tmux -f /dev/null new-session -d -s "[0] Root" -c "$ONE" "${1:-sh}"
  tmux set-option -g default-shell /bin/sh
  tmux new-window -d -t "=[0] Root:3" -c "$TWO" "sh"
}

start_server_with_nvim() {
  start_server "exec $(mise -C "$ZZD_ROOT" which nvim) --clean"
  wait_for nvim first_window_program
}

first_window_program() {
  tmux display-message -p -t '=[0] Root:0' '#{pane_current_command}'
}

windows() {
  tmux list-windows -a -F \
    '#{session_name}:#{window_index}=#{pane_current_path}'
}

wait_for() {
  local expected="$1" n
  shift

  for n in 1 2 3 4 5 6 7 8 9 10; do
    if [ "$("$@")" = "$expected" ]; then
      return 0
    fi

    sleep 0.3
  done

  printf 'after %s tries: %s\n' "$n" "$("$@")"
  return 1
}

@test "backup saves every window and restore rebuilds them" {
  start_server
  expected="$(printf '[0] Root:0=%s\n[0] Root:3=%s' "$ONE" "$TWO")"
  wait_for "$expected" windows

  run "$SESSIONS" tmux backup
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: saved 2 windows to $BACKUP"
  [ "$(cat "$BACKUP")" = "$expected" ]

  tmux kill-server
  run "$SESSIONS" tmux restore
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: restored 2 windows"
  wait_for "$expected" windows
}

@test "restore moves an existing shell window back to its directory" {
  start_server
  mkdir -p "${BACKUP%/*}"
  printf '[0] Root:0=%s\n[0] Root:3=%s\n' "$TWO" "$ONE" >"$BACKUP"

  run "$SESSIONS" tmux restore
  [ "$status" -eq 0 ]
  wait_for "$(cat "$BACKUP")" windows
}

@test "restore without a backup is an error" {
  run "$SESSIONS" tmux restore
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: no backup at $BACKUP" "fix: zzd tmux backup"
}

@test "backup leaves a running neovim alone" {
  start_server_with_nvim
  run "$SESSIONS" tmux backup
  [ "$status" -eq 0 ]
  [ "$(first_window_program)" = "nvim" ]
}

@test "clear and reload-shell skip neovim and the pane they run from" {
  start_server_with_nvim
  own="$(tmux new-window -d -P -F '#{pane_id}' -t '=[0] Root:5' sh)"

  TMUX_PANE="$own" run "$SESSIONS" tmux clear
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes"

  TMUX_PANE="$own" run "$SESSIONS" tmux reload-shell
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes" \
    "NOTE: this pane was skipped; run: exec /bin/sh"
}

@test "quit-nvim closes neovim and types nothing into other panes" {
  start_server_with_nvim
  run "$SESSIONS" tmux quit-nvim
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes"
  wait_for "[0] Root:3=$TWO" windows
  run tmux capture-pane -p -t "=[0] Root:3"
  [[ "$output" != *":q!"* ]] || false
}

@test "tmux commands without a server or with a bad name fail" {
  run "$SESSIONS" tmux clear
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: no tmux server is running"

  run "$SESSIONS" tmux explode
  [ "$status" -eq 2 ]
  zzd_contains "$output" "usage: zzd tmux"
}
