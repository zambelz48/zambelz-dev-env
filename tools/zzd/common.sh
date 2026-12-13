# shellcheck shell=bash

_tools_bin_dir() {
  printf '%s/.local/share/zzd/bin' "${ZZD_HOME:?}"
}

_tools_path_line() {
  # shellcheck disable=SC2016 # written to .zshenv, expanded by zsh
  printf 'export PATH="$HOME/.local/share/zzd/bin:$PATH"'
}

_tools_lock() {
  case "$1" in
    npm) printf '%s/tools/npm/pnpm-lock.yaml' "${ZZD_ROOT:?}" ;;
    *) printf '%s/tools/python/uv.lock' "${ZZD_ROOT:?}" ;;
  esac
}

_tools_stamp() {
  printf '%s/tools/%s.lock' "${ZZD_STATE_DIR:?}" "$1"
}

_tools_venv_uses_pinned_python() {
  local python
  python="$(zzd_tool python3)" || return 1
  [ "$1/bin/python" -ef "$python" ]
}

_tools_installed() {
  local lock stamp
  lock="$(_tools_lock "$1")"
  stamp="$(_tools_stamp "$1")"

  if [ ! -d "$2" ] || ! cmp -s "$lock" "$stamp"; then
    return 1
  fi

  case "$1" in
    python) _tools_venv_uses_pinned_python "$2" ;;
    *) ;;
  esac
}

_tools_record() {
  local stamp lock
  stamp="$(_tools_stamp "$1")"
  lock="$(_tools_lock "$1")"
  mkdir -p "${stamp%/*}"
  cp "$lock" "$stamp"
}

_tools_same() {
  local current
  current="$(cat "$1")" || return 1
  [ "$current" = "$2" ]
}

_tools_entries() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    if zzd_is_data_line "$line"; then
      printf '%s\n' "$line"
    fi
  done <"${ZZD_ROOT:?}/tools/zzd/bins"
}

_tools_target() {
  case "$2" in
    npm) printf '%s/tools/npm/node_modules/.bin/%s' "${ZZD_ROOT:?}" "$1" ;;
    *) printf '%s/tools/python/.venv/bin/%s' "${ZZD_ROOT:?}" "$1" ;;
  esac
}

_tools_path_dir() {
  local node
  case "$1" in
    npm)
      node="$(zzd_tool node)" || return 1
      printf '%s' "${node%/*}"
      ;;
    *) printf '%s/tools/python/.venv/bin' "${ZZD_ROOT:?}" ;;
  esac
}

_tools_runtime() {
  case "$1" in
    npm) printf 'node' ;;
    *) printf 'python' ;;
  esac
}

_tools_shims() {
  printf '%s/shims' "${MISE_DATA_DIR:-${ZZD_HOME:?}/.local/share/mise}"
}

_tools_wrapper() {
  local cmd="$1" kind="$2" dir target mise runtime shims
  dir="$(_tools_path_dir "$kind")" || return 1
  mise="$(command -v mise)" || return 1
  target="$(_tools_target "$cmd" "$kind")"
  runtime="$(_tools_runtime "$kind")"
  shims="$(_tools_shims)"
  # shellcheck disable=SC2016 # $PATH and $@ expand when the wrapper runs
  printf '%s\n' '#!/bin/sh' \
    "case \"\$(\"$mise\" which --plugin $cmd </dev/null 2>/dev/null)\" in" \
    "  '' | $runtime) ;;" \
    "  *) exec \"$shims/$cmd\" \"\$@\" ;;" \
    'esac' \
    "PATH=\"$dir:\$PATH\" exec \"$target\" \"\$@\""
}

_tools_npm_run() {
  local pnpm node
  if ! pnpm="$(zzd_tool pnpm)" || ! node="$(zzd_tool node)"; then
    zzd_error "pnpm or node is not installed by mise" "zzd apply mise"
    return 1
  fi
  (cd "${ZZD_ROOT:?}/tools/npm" && PATH="${node%/*}:$PATH" "$pnpm" "$@")
}

_tools_uv_run() {
  local uv python
  if ! uv="$(zzd_tool uv)" || ! python="$(zzd_tool python3)"; then
    zzd_error "uv or python is not installed by mise" "zzd apply mise"
    return 1
  fi
  (cd "${ZZD_ROOT:?}/tools/python" &&
    UV_PYTHON="$python" UV_PYTHON_DOWNLOADS=never "$uv" "$@")
}

_tools_install_npm() {
  local dir="${ZZD_ROOT:?}/tools/npm" output
  if _tools_installed npm "$dir/node_modules"; then
    zzd_ok "npm tools installed from pnpm-lock.yaml"
    return 0
  fi
  if _zzd_dry_run; then
    printf 'DRY-RUN: pnpm install --frozen-lockfile in %s\n' "$dir"
    return 0
  fi
  if ! output="$(_tools_npm_run install --frozen-lockfile 2>&1)"; then
    printf '%s\n' "$output"
    zzd_error "pnpm install --frozen-lockfile failed" \
      "cd $dir && pnpm install --lockfile-only"
    return 1
  fi
  _tools_record npm
  zzd_changed "installed npm tools from pnpm-lock.yaml"
}

_tools_install_python() {
  local dir="${ZZD_ROOT:?}/tools/python" output
  if _tools_installed python "$dir/.venv"; then
    zzd_ok "python tools installed from uv.lock"
    return 0
  fi
  if _zzd_dry_run; then
    printf 'DRY-RUN: uv sync --locked in %s\n' "$dir"
    return 0
  fi
  if ! output="$(_tools_uv_run sync --locked 2>&1)"; then
    printf '%s\n' "$output"
    zzd_error "uv sync --locked failed" "cd $dir && uv lock"
    return 1
  fi
  _tools_record python
  zzd_changed "installed python tools from uv.lock"
}
