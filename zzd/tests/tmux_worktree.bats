#!/usr/bin/env bats

setup() {
  load helpers
  zzd_test_setup
  zzd_tmux_setup
  ZZD="$ZZD_ROOT/zzd/bin/zzd"
  CONFIG="$HOME/.config/zzd/tmux-worktree.toml"
  PROJECT="$HOME/Dev/acme/be"
  GITHUB="$BATS_TEST_TMPDIR/github.git"
  SESSION="[acme][be] feat-login"

  git config --global user.name test
  git config --global user.email test@example.invalid
  git init -q --bare -b main "$GITHUB"
  mkdir -p "$PROJECT"
  git clone -q "$GITHUB" "$PROJECT/main" 2>/dev/null
  commit_in "$PROJECT/main" first
  git -C "$PROJECT/main" push -q -u origin HEAD:main 2>/dev/null
  cd "$PROJECT/main" || return 1
}

teardown() {
  zzd_tmux_teardown
}

commit_in() {
  git -C "$1" commit -q --allow-empty -m "$2"
}

push_from_elsewhere() {
  local branch="$1" message="$2" clone="$BATS_TEST_TMPDIR/elsewhere"
  rm -rf "$clone"
  git clone -q "$GITHUB" "$clone"
  git -C "$clone" checkout -q "$branch" 2>/dev/null ||
    git -C "$clone" checkout -q -b "$branch"
  commit_in "$clone" "$message"
  git -C "$clone" push -q origin "$branch" 2>/dev/null
}

last_commit() {
  git -C "$1" log -1 --format=%s
}

window_names() {
  tmux list-windows -t "=$1" -F '#{window_name}' | tr '\n' ' '
}

write_config() {
  mkdir -p "${CONFIG%/*}"
  cat >"$CONFIG"
}

nothing_was_created() {
  [ "$(ls "$PROJECT")" = "main" ]
  [ "$(git -C "$PROJECT/main" branch --format='%(refname:short)')" = "main" ]
  run tmux list-sessions
  [ "$status" -ne 0 ]
}

@test "new-session creates the folder, branch, session and windows" {
  mkdir sub
  cd sub
  run "$ZZD" tmux new-session "feat/login"
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: created $PROJECT/feat-login on branch feat/login" \
    "OK: created session $SESSION"
  [ "$(git -C "$PROJECT/feat-login" branch --show-current)" = "feat/login" ]
  [ "$(window_names "$SESSION")" = "ai-agent code console " ]
  [ "$(tmux list-panes -s -t "=$SESSION" -F '#{pane_current_path}' | sort -u)" \
    = "$PROJECT/feat-login" ]
  [ "$(tmux display-message -p -t "=$SESSION:" '#{window_name}')" = "ai-agent" ]
}

@test "a new branch starts from the newest main on github, without tracking it" {
  push_from_elsewhere main "newer on github"
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-login")" = "newer on github" ]
  run git -C "$PROJECT/feat-login" rev-parse --abbrev-ref '@{upstream}'
  [ "$status" -ne 0 ]
}

@test "a project without main starts from master" {
  git branch -q -m main master
  git push -q origin master 2>/dev/null
  git update-ref -d refs/remotes/origin/main
  cd "$PROJECT"
  git -C main worktree list >/dev/null
  mv main master
  cd master
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-login")" = "first" ]
}

@test "--from uses unpushed local commits, or newer ones on github" {
  git branch -q base
  git -C "$PROJECT/main" push -q origin base 2>/dev/null
  git checkout -q base
  commit_in . "local only"
  git checkout -q main
  run "$ZZD" tmux new-session feat/one --from base
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-one")" = "local only" ]

  git push -q origin base 2>/dev/null
  push_from_elsewhere base "github is ahead"
  run "$ZZD" tmux new-session feat/two --from base
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-two")" = "github is ahead" ]
}

@test "--from stops when both sides have commits the other lacks" {
  git branch -q base
  git push -q origin base 2>/dev/null
  push_from_elsewhere base "github side"
  git checkout -q base
  commit_in . "local side"
  git checkout -q main
  run "$ZZD" tmux new-session feat/login --from base
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: your base and the one on GitHub each have"
  [ ! -e "$PROJECT/feat-login" ]
}

@test "an existing branch is opened as it is, and --from is refused" {
  push_from_elsewhere feat/login "work on github"
  run "$ZZD" tmux new-session feat/login --from main
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: branch feat/login already exists on GitHub"

  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-login")" = "work on github" ]

  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: $PROJECT/feat-login already exists" \
    "OK: session $SESSION already exists"
}

@test "new-session creates nothing when the request cannot work" {
  run "$ZZD" tmux new-session feat/login --from ghost
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: there is no branch named ghost"
  nothing_was_created

  run "$ZZD" tmux new-session "feat/my login"
  [ "$status" -eq 1 ]
  zzd_contains "$output" 'ERROR: "feat/my login" is not a valid branch name'
  nothing_was_created

  git remote set-url origin "$BATS_TEST_TMPDIR/gone.git"
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: could not fetch from GitHub"
  nothing_was_created
}

@test "new-session puts everything back when tmux fails" {
  zzd_stub tmux 1
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: could not create the session"
  rm "$BATS_TEST_TMPDIR/stubs/tmux"
  nothing_was_created
}

@test "a project in another layout is refused" {
  git init -q -b main "$HOME/dotfiles"
  commit_in "$HOME/dotfiles" first
  cd "$HOME/dotfiles"
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "is not laid out as <project>/<branch>/"
  [ ! -e "$HOME/feat-login" ]

  cd "$BATS_TEST_TMPDIR"
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: this folder is not in a git project"
}

@test "the config sets windows and the main branch per project" {
  git checkout -q -b develop
  commit_in . "on develop"
  git push -q origin develop 2>/dev/null
  git checkout -q main
  git worktree add -q "$PROJECT/develop" develop
  write_config <<'EOF'
windows = ["shell"]

[projects."~/Dev/acme/be"]
main_branch = "develop"
windows = ["code", "my tests"]
EOF
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 0 ]
  [ "$(last_commit "$PROJECT/feat-login")" = "on develop" ]
  [ "$(window_names "$SESSION")" = "code my tests " ]
}

@test "kill-session removes the folder, worktree and session but keeps the branch" {
  "$ZZD" tmux new-session feat/login
  commit_in "$PROJECT/feat-login" "never pushed"
  cd "$PROJECT/feat-login"
  run "$ZZD" tmux kill-session feat/login
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: removed $PROJECT/feat-login" \
    "INFO: branch feat/login was kept" "OK: removed session $SESSION"
  [ ! -e "$PROJECT/feat-login" ]
  [ "$(git -C "$PROJECT/main" worktree list | wc -l | tr -d ' ')" -eq 1 ]
  [ "$(git -C "$PROJECT/main" log -1 --format=%s feat/login)" = "never pushed" ]
  run tmux has-session -t "=$SESSION"
  [ "$status" -ne 0 ]
}

@test "kill-session keeps uncommitted work unless it is forced" {
  "$ZZD" tmux new-session feat/login
  printf 'draft\n' >"$PROJECT/feat-login/notes.txt"
  run "$ZZD" tmux kill-session feat-login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "notes.txt" "has uncommitted changes" "--force"
  [ -f "$PROJECT/feat-login/notes.txt" ]
  tmux has-session -t "=$SESSION"

  run "$ZZD" tmux kill-session feat/login --force
  [ "$status" -eq 0 ]
  [ ! -e "$PROJECT/feat-login" ]
}

@test "kill-session keeps commits that are on no branch" {
  "$ZZD" tmux new-session feat/login
  git -C "$PROJECT/feat-login" checkout -q --detach
  commit_in "$PROJECT/feat-login" "loose commit"
  run "$ZZD" tmux kill-session feat/login
  [ "$status" -eq 1 ]
  zzd_contains "$output" "loose commit" "has commits that are on no branch"
  [ -d "$PROJECT/feat-login" ]
}

has_branch() {
  git -C "$PROJECT/main" show-ref --verify --quiet "refs/heads/$1"
}

commit_file() {
  printf '%s\n' "$2" >"$1/$2.txt"
  git -C "$1" add -A
  git -C "$1" commit -q -m "$2"
}

@test "--delete-branch stops before removing anything when commits would be lost" {
  "$ZZD" tmux new-session feat/login
  commit_file "$PROJECT/feat-login" unpushed
  run "$ZZD" tmux kill-session feat/login --delete-branch
  [ "$status" -eq 1 ]
  zzd_contains "$output" "unpushed" \
    "ERROR: branch feat/login has commits that are only on this machine"
  [ -d "$PROJECT/feat-login" ]
  has_branch feat/login
  tmux has-session -t "=$SESSION"

  run "$ZZD" tmux kill-session feat/login --delete-branch --force
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: deleted branch feat/login"
  [ ! -e "$PROJECT/feat-login" ]
  ! has_branch feat/login || false
}

@test "--delete-branch deletes a branch that is pushed, and leaves github alone" {
  "$ZZD" tmux new-session feat/login
  commit_file "$PROJECT/feat-login" pushed
  git push -q origin feat/login 2>/dev/null
  run "$ZZD" tmux kill-session feat/login --delete-branch
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: deleted branch feat/login"
  ! has_branch feat/login || false
  git -C "$GITHUB" show-ref --verify --quiet refs/heads/feat/login
}

@test "--delete-branch recognises a squash merge after github deleted the branch" {
  "$ZZD" tmux new-session feat/login
  commit_file "$PROJECT/feat-login" one
  commit_file "$PROJECT/feat-login" two
  git push -q origin feat/login 2>/dev/null
  git clone -q "$GITHUB" "$BATS_TEST_TMPDIR/merger"
  git -C "$BATS_TEST_TMPDIR/merger" merge -q --squash origin/feat/login >/dev/null
  git -C "$BATS_TEST_TMPDIR/merger" commit -q -m "squashed"
  commit_file "$BATS_TEST_TMPDIR/merger" later
  git -C "$BATS_TEST_TMPDIR/merger" push -q origin main 2>/dev/null
  git -C "$GITHUB" update-ref -d refs/heads/feat/login

  run "$ZZD" tmux kill-session feat/login --delete-branch
  [ "$status" -eq 0 ]
  ! has_branch feat/login || false
}

@test "--delete-branch does not trust a github branch that is gone" {
  "$ZZD" tmux new-session feat/login
  commit_file "$PROJECT/feat-login" abandoned
  git push -q origin feat/login 2>/dev/null
  git -C "$GITHUB" update-ref -d refs/heads/feat/login
  run "$ZZD" tmux kill-session feat/login --delete-branch
  [ "$status" -eq 1 ]
  has_branch feat/login
  [ -d "$PROJECT/feat-login" ]
}

@test "--delete-branch works after an earlier kill-session, and not on another branch" {
  "$ZZD" tmux new-session feat/login
  "$ZZD" tmux kill-session feat/login
  has_branch feat/login
  run "$ZZD" tmux kill-session feat/login --delete-branch
  [ "$status" -eq 0 ]
  ! has_branch feat/login || false

  "$ZZD" tmux new-session feat/login
  git -C "$PROJECT/feat-login" checkout -q -b hotfix
  run "$ZZD" tmux kill-session feat/login --delete-branch --force
  [ "$status" -eq 1 ]
  zzd_contains "$output" "is on branch hotfix"
  has_branch hotfix
  has_branch feat/login
  [ -d "$PROJECT/feat-login" ]
}

@test "kill-session never removes main, and reports an unknown name" {
  run "$ZZD" tmux kill-session main --force --delete-branch
  [ "$status" -eq 1 ]
  zzd_contains "$output" "is the main folder; it is never removed"
  [ -d "$PROJECT/main" ]

  run "$ZZD" tmux kill-session feat/ghost
  [ "$status" -eq 1 ]
  zzd_contains "$output" "ERROR: there is no worktree or session for feat/ghost"
}

@test "kill-session cleans up after a folder deleted by hand" {
  "$ZZD" tmux new-session feat/login
  rm -rf "$PROJECT/feat-login"
  run "$ZZD" tmux kill-session feat/login
  [ "$status" -eq 0 ]
  [ "$(git worktree list | wc -l | tr -d ' ')" -eq 1 ]
  run tmux has-session -t "=$SESSION"
  [ "$status" -ne 0 ]
}

@test "config without --worktree is an error and creates nothing" {
  run "$ZZD" tmux config
  [ "$status" -eq 2 ]
  zzd_contains "$output" "ERROR: which config?" \
    "fix: zzd tmux config --worktree"

  run "$ZZD" tmux config --foo
  [ "$status" -eq 2 ]
  zzd_contains "$output" "ERROR: which config?"
  [ ! -e "$CONFIG" ]
}

@test "config --worktree creates the file, opens it and checks it" {
  zzd_stub editor 0
  VISUAL="" EDITOR="editor --wait" run "$ZZD" tmux config --worktree
  [ "$status" -eq 0 ]
  zzd_contains "$output" "OK: $CONFIG is valid"
  [ "$(zzd_calls editor)" = "--wait $CONFIG" ]
  [ "$(cat "$CONFIG")" = 'windows = ["ai-agent", "code", "console"]' ]

  write_config <<'EOF'
window = ["code"]

[projects."~/Dev/ghost"]
windows = []
EOF
  VISUAL="" EDITOR=editor run "$ZZD" tmux config --worktree
  [ "$status" -eq 1 ]
  zzd_contains "$output" "unknown setting 'window'" \
    'project "~/Dev/ghost": windows must be a list'
  run "$ZZD" tmux new-session feat/login
  [ "$status" -eq 1 ]
  nothing_was_created
}

@test "config --worktree reports a project folder that does not exist" {
  zzd_stub editor 0
  write_config <<'EOF'
[projects."~/Dev/ghost"]
main_branch = "main"
EOF
  VISUAL="" EDITOR=editor run "$ZZD" tmux config --worktree
  [ "$status" -eq 1 ]
  zzd_contains "$output" 'project "~/Dev/ghost": the folder does not exist'
}
