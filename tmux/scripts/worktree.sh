#!/usr/bin/env bash
set -u
unset ZZD_RUN_LOG

# shellcheck source=../../zzd/lib/log.sh
. "${ZZD_ROOT:?}/zzd/lib/log.sh"
# shellcheck source=../../zzd/lib/paths.sh
. "$ZZD_ROOT/zzd/lib/paths.sh"

config_file="${ZZD_HOME:?}/.config/zzd/tmux-worktree.toml"
projects_root="$ZZD_HOME/Dev"
project=""
main_folder=""
main_branch=""
windows=""
worktrees=""
created_worktree=""
created_branch=""
created_session=""

die() {
  zzd_error "$@" >&2
  exit 1
}

usage() {
  cat >&2 <<'EOF'
usage: zzd tmux new-session <branch> [--from <branch>]
       zzd tmux kill-session <branch> [--delete-branch] [--force]
       zzd tmux config --worktree
EOF
  exit 2
}

config_tool() {
  zzd_python "$ZZD_ROOT/tmux/scripts/worktree_config.py" "$@"
}

repo_git() {
  git -C "$main_folder" "$@"
}

has_ref() {
  repo_git show-ref --verify --quiet "$1"
}

folder_name() {
  printf '%s' "${1//\//-}"
}

branch_at() {
  local line folder=""

  while IFS= read -r line; do
    case "$line" in
      "worktree "*) folder="${line#worktree }" ;;
      "branch refs/heads/"*)
        if [ "$folder" = "$1" ]; then
          printf '%s' "${line#branch refs/heads/}"
          return 0
        fi
        ;;
      *) ;;
    esac
  done <<<"$worktrees"
}

is_worktree() {
  grep -Fxq "worktree $1" <<<"$worktrees"
}

folder_of_branch() {
  local line folder=""

  while IFS= read -r line; do
    case "$line" in
      "worktree "*) folder="${line#worktree }" ;;
      "branch refs/heads/$1")
        printf '%s' "$folder"
        return 0
        ;;
      *) ;;
    esac
  done <<<"$worktrees"
}

use_main_folder() {
  local candidate="$1" line name
  name="$(folder_name "$candidate")"

  while IFS= read -r line; do
    case "$line" in
      "worktree "*"/$name")
        main_folder="${line#worktree }"
        project="${main_folder%/*}"
        main_branch="$candidate"
        return 0
        ;;
      *) ;;
    esac
  done <<<"$worktrees"

  return 1
}

find_project() {
  local settings configured here

  worktrees="$(git worktree list --porcelain 2>/dev/null)" ||
    die "this folder is not in a git project" "cd into the project first"
  here="${worktrees%%$'\n'*}"
  here="${here#worktree }"

  settings="$(config_tool read "$config_file" "${here%/*}")" || exit 1
  configured="${settings%%$'\n'*}"
  windows="${settings#*$'\n'}"

  if [ -n "$configured" ]; then
    if use_main_folder "$configured"; then
      return 0
    fi
  elif use_main_folder main || use_main_folder master; then
    return 0
  fi

  die "$here is not laid out as <project>/<branch>/" \
    "keep the main branch in a folder named after it, such as ${here%/*}/<project>/main"
}

forget_deleted_folder() {
  if is_worktree "$1" && [ ! -d "$1" ]; then
    repo_git worktree prune
    worktrees="$(repo_git worktree list --porcelain)"
    zzd_ok "$1 was already deleted; git no longer lists it"
  fi
}

session_name() {
  local relative="${project##*/}" part name=""

  case "$project" in
    "$projects_root"/*) relative="${project#"$projects_root"/}" ;;
    *) ;;
  esac

  while [ -n "$relative" ]; do
    part="${relative%%/*}"
    name="${name}[$part]"
    relative="${relative#"$part"}"
    relative="${relative#/}"
  done

  name="$name ${1##*/}"
  name="${name//./_}"
  printf '%s' "${name//:/_}"
}

has_session() {
  tmux has-session -t "=$1" 2>/dev/null
}

undo() {
  if [ -n "$created_session" ]; then
    tmux kill-session -t "=$created_session" 2>/dev/null
  fi

  if [ -n "$created_worktree" ] && [ -e "$created_worktree" ]; then
    repo_git worktree remove --force "$created_worktree" 2>/dev/null ||
      rm -rf "$created_worktree"
    repo_git worktree prune
  fi

  if [ -n "$created_branch" ] && has_ref "refs/heads/$created_branch"; then
    repo_git branch -q -D "$created_branch"
  fi
}

fail_and_undo() {
  undo
  die "$@"
}

interrupted() {
  fail_and_undo "interrupted; everything created so far was removed"
}

is_ancestor() {
  repo_git merge-base --is-ancestor "$1" "$2"
}

start_point() {
  local from="$1" local_ref="refs/heads/$1" remote_ref="refs/remotes/origin/$1"

  if ! has_ref "$remote_ref"; then
    if ! has_ref "$local_ref"; then
      die "there is no branch named $from"
    fi

    printf '%s' "$local_ref"
    return 0
  fi

  if [ "$from" = "$main_branch" ] || ! has_ref "$local_ref" ||
    is_ancestor "$local_ref" "$remote_ref"; then
    printf '%s' "$remote_ref"
    return 0
  fi

  if is_ancestor "$remote_ref" "$local_ref"; then
    printf '%s' "$local_ref"
    return 0
  fi

  die "your $from and the one on GitHub each have commits the other lacks" \
    "bring them together, then run this again"
}

fetch_origin() {
  if ! repo_git remote get-url origin >/dev/null 2>&1; then
    return 0
  fi

  if ! repo_git fetch --quiet origin; then
    die "could not fetch from GitHub; nothing was changed" \
      "check your connection, then run this again"
  fi
}

add_worktree() {
  local branch="$1" from="$2" target="$3" start

  if has_ref "refs/heads/$branch"; then
    if [ -n "$from" ]; then
      die "branch $branch already exists, so --from cannot be used" \
        "zzd tmux new-session \"$branch\""
    fi

    created_worktree="$target"
    repo_git worktree add --quiet "$target" "$branch"
    return
  fi

  fetch_origin

  if has_ref "refs/remotes/origin/$branch"; then
    if [ -n "$from" ]; then
      die "branch $branch already exists on GitHub, so --from cannot be used" \
        "zzd tmux new-session \"$branch\""
    fi

    created_worktree="$target"
    created_branch="$branch"
    repo_git worktree add --quiet --track -b "$branch" "$target" \
      "refs/remotes/origin/$branch"
    return
  fi

  start="$(start_point "${from:-$main_branch}")" || exit 1
  created_worktree="$target"
  created_branch="$branch"
  repo_git worktree add --quiet --no-track -b "$branch" "$target" "$start"
}

create_session() {
  local session="$1" folder="$2" window first=1

  while IFS= read -r window; do
    if [ "$first" -eq 1 ]; then
      tmux new-session -d -s "$session" -n "$window" -c "$folder" || return 1
      created_session="$session"
      first=0
    else
      tmux new-window -d -t "=$session:" -n "$window" -c "$folder" || return 1
    fi
  done <<<"$windows"

  tmux select-window -t "=$session:^"
}

open_session() {
  local session="$1"

  if [ -n "${TMUX:-}" ]; then
    tmux switch-client -t "=$session"
  elif [ -t 0 ] && [ -t 1 ]; then
    exec tmux attach-session -t "=$session"
  else
    zzd_info "open it with: tmux attach-session -t \"=$session\""
  fi
}

ensure_worktree() {
  local branch="$1" from="$2" target="$3" elsewhere
  elsewhere="$(folder_of_branch "$branch")"

  if [ "$elsewhere" = "$target" ]; then
    if [ -n "$from" ]; then
      die "branch $branch already exists, so --from cannot be used" \
        "zzd tmux new-session \"$branch\""
    fi

    zzd_ok "$target already exists"
    return 0
  fi

  if [ -n "$elsewhere" ]; then
    die "branch $branch is already open in $elsewhere"
  fi

  if [ -e "$target" ]; then
    die "$target already exists and is not on branch $branch"
  fi

  add_worktree "$branch" "$from" "$target" ||
    fail_and_undo "could not create the worktree; everything was put back"
  zzd_ok "created $target on branch $branch"
}

new_session() {
  local branch="" from="" target session

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --from)
        from="${2:-}"

        if [ -z "$from" ]; then
          usage
        fi

        shift
        ;;
      -*) usage ;;
      *)
        if [ -n "$branch" ]; then
          usage
        fi

        branch="$1"
        ;;
    esac

    shift
  done

  if [ -z "$branch" ]; then
    usage
  fi

  if ! git check-ref-format "refs/heads/$branch"; then
    die "\"$branch\" is not a valid branch name"
  fi

  find_project
  target="$project/$(folder_name "$branch")"
  session="$(session_name "$target")"
  forget_deleted_folder "$target"

  trap interrupted INT TERM
  ensure_worktree "$branch" "$from" "$target"

  if has_session "$session"; then
    zzd_ok "session $session already exists"
  elif create_session "$session" "$target"; then
    zzd_ok "created session $session"
  else
    fail_and_undo "could not create the session; everything was put back"
  fi

  trap - INT TERM
  open_session "$session"
}

stop_if_work_would_be_lost() {
  local target="$1" changes lost
  changes="$(git -C "$target" status --porcelain)" ||
    die "cannot read the state of $target; nothing was removed"

  if [ -n "$changes" ]; then
    printf '%s\n' "$changes" >&2
    die "$target has uncommitted changes; nothing was removed" \
      "commit them, or add --force to delete them"
  fi

  if git -C "$target" symbolic-ref --quiet HEAD >/dev/null; then
    return 0
  fi

  lost="$(git -C "$target" log --oneline HEAD --not --branches --remotes --tags)"

  if [ -n "$lost" ]; then
    printf '%s\n' "$lost" >&2
    die "$target has commits that are on no branch; nothing was removed" \
      "create a branch for them, or add --force to delete them"
  fi
}

leave_session() {
  local session="$1" current main_session

  if [ -z "${TMUX:-}" ]; then
    return 0
  fi

  current="$(tmux display-message -p '#{session_name}')"

  if [ "$current" != "$session" ]; then
    return 0
  fi

  main_session="$(session_name "$main_folder")"
  tmux switch-client -t "=$main_session" 2>/dev/null ||
    tmux switch-client -n 2>/dev/null
}

is_in_main() {
  local branch_ref="$1" main_ref="$2" merged main_tree

  if is_ancestor "$branch_ref" "$main_ref"; then
    return 0
  fi

  merged="$(repo_git merge-tree --write-tree "$main_ref" "$branch_ref" \
    2>/dev/null)" || return 1
  main_tree="$(repo_git rev-parse "$main_ref^{tree}")" || return 1
  [ "$merged" = "$main_tree" ]
}

is_on_github() {
  local answer
  answer="$(repo_git ls-remote origin "refs/heads/$1" 2>/dev/null)" || return 1
  [ -n "$answer" ] && is_ancestor "refs/heads/$1" "${answer%%[[:space:]]*}"
}

stop_if_branch_would_be_lost() {
  local branch="$1" main_ref="refs/remotes/origin/$main_branch"
  fetch_origin

  if ! has_ref "$main_ref"; then
    main_ref="refs/heads/$main_branch"
  fi

  if is_in_main "refs/heads/$branch" "$main_ref" || is_on_github "$branch"; then
    return 0
  fi

  repo_git log --oneline "refs/heads/$branch" --not "$main_ref" >&2
  die "branch $branch has commits that are only on this machine; nothing was removed" \
    "push or merge them, or add --force to delete them"
}

branch_to_delete() {
  local requested="$1" target="$2" current folder
  current="$(branch_at "$target")"

  if [ -n "$current" ]; then
    folder="$(folder_name "$current")"

    if [ "$folder" != "${target##*/}" ]; then
      die "$target is on branch $current; nothing was removed" \
        "run it without --delete-branch, then delete the branch you mean"
    fi

    printf '%s' "$current"
  elif has_ref "refs/heads/$requested"; then
    printf '%s' "$requested"
  fi
}

remove_worktree() {
  local target="$1" force="$2" flags=()

  if [ "$force" -eq 1 ]; then
    flags=(--force)
  else
    stop_if_work_would_be_lost "$target"
  fi

  repo_git worktree remove ${flags[@]+"${flags[@]}"} "$target" ||
    die "git could not remove $target"
  zzd_ok "removed $target"
}

kill_session() {
  local branch="" force=0 delete_branch=0 target session arg kept doomed=""
  local found=0

  for arg in "$@"; do
    case "$arg" in
      --force) force=1 ;;
      --delete-branch) delete_branch=1 ;;
      -*) usage ;;
      *)
        if [ -n "$branch" ]; then
          usage
        fi

        branch="$arg"
        ;;
    esac
  done

  if [ -z "$branch" ]; then
    usage
  fi

  find_project
  target="$project/$(folder_name "$branch")"
  session="$(session_name "$target")"
  cd "$project" || exit 1

  if [ "$target" = "$main_folder" ]; then
    die "$target is the main folder; it is never removed"
  fi

  if is_worktree "$target"; then
    found=1
    forget_deleted_folder "$target"
  fi

  if [ "$delete_branch" -eq 1 ]; then
    doomed="$(branch_to_delete "$branch" "$target")" || exit 1
  fi

  if [ -n "$doomed" ] && [ "$force" -eq 0 ]; then
    stop_if_branch_would_be_lost "$doomed"
  fi

  if is_worktree "$target"; then
    kept="$(branch_at "$target")"
    remove_worktree "$target" "$force"

    if [ -n "$kept" ] && [ -z "$doomed" ]; then
      zzd_info "branch $kept was kept"
    fi
  fi

  if [ -n "$doomed" ]; then
    repo_git branch -q -D "$doomed" || die "git could not delete branch $doomed"
    zzd_ok "deleted branch $doomed"
    found=1
  fi

  if has_session "$session"; then
    zzd_ok "removed session $session"
    leave_session "$session"
    tmux kill-session -t "=$session"
    found=1
  fi

  if [ "$found" -eq 0 ]; then
    die "there is no worktree or session for $branch"
  fi
}

open_config() {
  local editor

  if [ "$*" != "--worktree" ]; then
    zzd_error "which config?" "zzd tmux config --worktree" >&2
    exit 2
  fi

  if [ ! -e "$config_file" ]; then
    config_tool create "$config_file" || exit 1
  fi

  read -r -a editor <<<"${VISUAL:-${EDITOR:-nvim}}"
  "${editor[@]}" "$config_file" || die "the editor failed: ${editor[*]}"
  config_tool check "$config_file" || exit 1
  zzd_ok "$config_file is valid"
}

command="${1:-}"
shift

case "$command" in
  new-session) new_session "$@" ;;
  kill-session) kill_session "$@" ;;
  config) open_config "$@" ;;
  *) usage ;;
esac
