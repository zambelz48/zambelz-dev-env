#!/usr/bin/env bats

setup() {
  load helpers
  zzd_test_setup
  zzd_tmux_setup
  ZZD="$ZZD_ROOT/zzd/bin/zzd"
  BACKUP="$HOME/.tmux/.tmp/backup_tmux_sessions"
  ONE="$BATS_TEST_TMPDIR/first dir"
  TWO="$BATS_TEST_TMPDIR/second"
  mkdir -p "$ONE" "$TWO"
}

teardown() {
  zzd_tmux_teardown
}

start_server() {
  tmux -f /dev/null new-session -d -s "[0] Root" -c "$ONE" "${1:-exec sh}"
  tmux set-option -g default-shell /bin/sh
  tmux new-window -d -t "=[0] Root:3" -n console -c "$TWO" "exec sh"
}

start_server_with_nvim() {
  start_server "exec $(mise -C "$ZZD_ROOT" which nvim) --clean"
  zzd_wait_for nvim first_window_program
}

first_window_program() {
  tmux display-message -p -t '=[0] Root:0' '#{pane_current_command}'
}

windows() {
  tmux list-windows -a -F \
    '#{session_name}:#{window_index}=#{pane_current_path}'
}

window_names() {
  tmux list-windows -a -F '#{window_index}=#{?automatic-rename,,#{window_name}}'
}

@test "backup saves every window with its name and restore rebuilds them" {
  start_server
  expected="$(printf '[0] Root:0=%s\n[0] Root:3=%s' "$ONE" "$TWO")"
  zzd_wait_for "$expected" windows

  run "$ZZD" tmux backup
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: saved 2 windows to $BACKUP"
  [ "$(cat "$BACKUP")" = \
    "$(printf '[0] Root:0=%s\n[0] Root:3=%s/./console' "$ONE" "$TWO")" ]

  tmux kill-server
  run "$ZZD" tmux restore
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: restored 2 windows"
  zzd_wait_for "$expected" windows
  [ "$(window_names)" = "$(printf '0=\n3=console')" ]
}

@test "backup and restore keep names without a utf-8 locale and in the root folder" {
  export LC_ALL=C
  start_server
  tmux new-window -d -t "=[0] Root:4" -n top -c / "exec sh"
  zzd_wait_for "$(printf '[0] Root:0=%s\n[0] Root:3=%s\n[0] Root:4=/' \
    "$ONE" "$TWO")" windows
  "$ZZD" tmux backup
  tmux kill-server

  run "$ZZD" tmux restore
  [ "$status" -eq 0 ]
  [ "$(window_names)" = "$(printf '0=\n3=console\n4=top')" ]
  zzd_wait_for "$(printf '[0] Root:0=%s\n[0] Root:3=%s\n[0] Root:4=/' \
    "$ONE" "$TWO")" windows
}

@test "restore reads a backup without names and moves idle windows" {
  start_server
  mkdir -p "${BACKUP%/*}"
  printf '[0] Root:0=%s\n[0] Root:3=%s\n' "$TWO" "$ONE" >"$BACKUP"

  run "$ZZD" tmux restore
  [ "$status" -eq 0 ]
  zzd_wait_for "$(cat "$BACKUP")" windows
}

@test "restore without a backup is an error" {
  run "$ZZD" tmux restore
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: no backup at $BACKUP" "fix: zzd tmux backup"
}

@test "backup leaves a running neovim alone" {
  start_server_with_nvim
  run "$ZZD" tmux backup
  [ "$status" -eq 0 ]
  [ "$(first_window_program)" = "nvim" ]
}

@test "clear and reload-shell skip neovim and the pane they run from" {
  start_server_with_nvim
  own="$(tmux new-window -d -P -F '#{pane_id}' -t '=[0] Root:5' 'exec sh')"

  TMUX_PANE="$own" run "$ZZD" tmux clear
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes"

  TMUX_PANE="$own" run "$ZZD" tmux reload-shell
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes" \
    "NOTE: this pane was skipped; run: exec /bin/sh"
}

@test "clear and reload-shell leave a running program alone" {
  start_server
  tmux send-keys -t '=[0] Root:0' 'cat' Enter
  zzd_wait_for cat first_window_program

  run "$ZZD" tmux clear
  zzd_contains "$output" "OK: sent to 1 panes"
  run "$ZZD" tmux reload-shell
  zzd_contains "$output" "OK: sent to 1 panes"
  sleep 0.5
  [ "$(first_window_program)" = "cat" ]
}

@test "commands that look for idle shells stop when ps is missing" {
  start_server
  "$ZZD" tmux backup
  zzd_hide_command ps

  for action in clear reload-shell restore; do
    run "$ZZD" tmux "$action"
    [ "$status" -eq 1 ]
    zzd_contains "$output" "ERROR: ps is not installed" \
      "fix: zzd apply packages"
  done
}

@test "quit-nvim closes neovim and types nothing into other panes" {
  start_server_with_nvim
  run "$ZZD" tmux quit-nvim
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: sent to 1 panes"
  zzd_wait_for "[0] Root:3=$TWO" windows
  run tmux capture-pane -p -t "=[0] Root:3"
  [[ "$output" != *":q!"* ]] || false
}

@test "tmux commands without a server or with a bad name fail" {
  run "$ZZD" tmux clear
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: no tmux server is running"

  run "$ZZD" tmux explode
  [ "$status" -eq 2 ]
  zzd_contains "$output" "usage: zzd tmux"
}
