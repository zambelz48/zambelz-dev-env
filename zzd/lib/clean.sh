# shellcheck shell=bash

_zzd_clean_commands() {
  cat <<'EOF'
npm cache|npm cache clean --force
pnpm store|pnpm store prune
yarn cache|yarn cache clean
bun cache|bun pm cache rm
uv cache|uv cache prune
pip cache|pip3 cache purge
homebrew|brew cleanup -s --prune=all
go build cache|go clean -cache -testcache
EOF
}

_zzd_clean_directories() {
  cat <<EOF
homebrew downloads|${ZZD_HOME:?}/Library/Caches/Homebrew
xcode deriveddata|$ZZD_HOME/Library/Developer/Xcode/DerivedData
gradle caches|$ZZD_HOME/.gradle/caches
cargo registry cache|$ZZD_HOME/.cargo/registry/cache
pip cache directory|$ZZD_HOME/.cache/pip
uv cache directory|$ZZD_HOME/.cache/uv
EOF
}

_zzd_clean_slow_commands() {
  printf 'go module cache|go clean -modcache\n'
}

_zzd_clean_slow_directories() {
  cat <<EOF
cargo registry sources|$ZZD_HOME/.cargo/registry/src
macos user caches|$ZZD_HOME/Library/Caches
linux user caches|$ZZD_HOME/.cache
EOF
}

_zzd_clean_size() {
  local usage
  usage="$(du -shx "$1" 2>/dev/null)" || true
  printf '%s' "${usage%%$'\t'*}"
}

_zzd_clean_is_macos() {
  local system
  system="$(uname -s)"
  [ "$system" = "Darwin" ]
}

_zzd_clean_report_free() {
  local mount="/" table free

  if _zzd_clean_is_macos; then
    mount="/System/Volumes/Data"
  fi

  table="$(df -Pk "$mount")" || return 0
  free="$(awk 'NR == 2 { printf "%.2f GB", $4 / 1048576 }' <<<"$table")"
  zzd_info "free: $free"
}

_zzd_clean_command() {
  local mode="$1" label="$2" line="$3" argv
  read -r -a argv <<<"$line"

  if ! command -v "${argv[0]}" >/dev/null 2>&1; then
    return 0
  fi

  case "$mode" in
    list) zzd_info "$label" ;;
    dry-run) printf 'DRY-RUN: %s\n' "$line" ;;
    *)
      if "${argv[@]}" </dev/null >/dev/null 2>&1; then
        zzd_changed "cleaned $label"
      else
        zzd_warn "could not clean $label" "$line"
      fi
      ;;
  esac
}

_zzd_clean_directory() {
  local mode="$1" label="$2" dir="$3" size

  if [ ! -d "$dir" ]; then
    return 0
  fi

  size="$(_zzd_clean_size "$dir")"

  case "$mode" in
    list) zzd_info "$label: $size in $dir" ;;
    dry-run) printf 'DRY-RUN: empty %s (%s)\n' "$dir" "$size" ;;
    *)
      if find "$dir" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null; then
        zzd_changed "cleaned $label ($size)"
      else
        zzd_warn "could not empty all of $dir"
      fi
      ;;
  esac
}

_zzd_clean_rows() {
  local action="$1" mode="$2" rows="$3" label value

  while IFS='|' read -r label value; do
    "$action" "$mode" "$label" "$value"
  done <<<"$rows"
}

_zzd_clean_old_entries() {
  local mode="$1" dir="$2" days="$3" user

  if [ -z "$dir" ] || [ ! -d "$dir" ]; then
    return 0
  fi

  case "$mode" in
    list) zzd_info "your files in $dir older than $days days" ;;
    dry-run)
      printf 'DRY-RUN: delete your files in %s older than %s days\n' \
        "$dir" "$days"
      ;;
    *)
      user="$(id -un)"

      if find "$dir/" -mindepth 1 -maxdepth 1 -mtime "+$days" -user "$user" \
        -exec rm -rf {} + 2>/dev/null; then
        zzd_changed "deleted your files in $dir older than $days days"
      else
        zzd_warn "could not delete all of your old files in $dir"
      fi
      ;;
  esac
}

_zzd_clean_temporary() {
  local mode="$1" dir

  if _zzd_clean_is_macos; then
    dir="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)" || dir=""
    _zzd_clean_old_entries "$mode" "$dir" 1
    dir="$(getconf DARWIN_USER_CACHE_DIR 2>/dev/null)" || dir=""
    _zzd_clean_old_entries "$mode" "$dir" 7
  fi

  _zzd_clean_old_entries "$mode" /tmp 7
}

_zzd_clean_tools_are_current() {
  ZZD_RUN_LOG="" zzd_module_run tools doctor >/dev/null 2>&1
}

_zzd_clean_unused_versions() {
  local mode="$1" versions tool version count=0

  if ! versions="$(mise -C "$ZZD_HOME" ls --prunable --no-header 2>/dev/null)"; then
    zzd_warn "could not list unused tool versions" "zzd apply mise"
    return 0
  fi

  if [ -z "$versions" ]; then
    zzd_ok "no unused tool versions"
    return 0
  fi

  while read -r tool version _; do
    count=$((count + 1))

    case "$mode" in
      list) zzd_info "unused tool version: $tool@$version" ;;
      dry-run) printf 'DRY-RUN: uninstall %s@%s\n' "$tool" "$version" ;;
      *) ;;
    esac
  done <<<"$versions"

  if [ "$mode" != "run" ]; then
    return 0
  fi

  if ! _zzd_clean_tools_are_current; then
    zzd_warn "unused tool versions were kept: the npm or Python tools may still use them" \
      "zzd apply tools, then zzd clean"
    return 0
  fi

  if mise -C "$ZZD_HOME" prune --tools --yes >/dev/null 2>&1; then
    zzd_changed "uninstalled $count unused tool versions"
  else
    zzd_warn "could not uninstall every unused tool version" "mise prune"
  fi
}

_zzd_clean_report_held() {
  local open held line

  if ! command -v lsof >/dev/null 2>&1; then
    return 0
  fi

  open="$(lsof -nP +L1 2>/dev/null)" || true
  held="$(awk '
    NR > 1 && $7 ~ /^[0-9]+$/ && $7 > 104857600 && !seen[$2, $7]++ {
      printf "%s (pid %s) %.0f MB\n", $1, $2, $7 / 1048576
    }' <<<"$open")"

  while IFS= read -r line; do
    if [ -n "$line" ]; then
      zzd_info "deleted file still held open until it restarts: $line"
    fi
  done <<<"$held"
}

zzd_clean() {
  local arg mode="run" aggressive=0 rows

  for arg in "$@"; do
    case "$arg" in
      --list) mode="list" ;;
      --dry-run) mode="dry-run" ;;
      --aggressive) aggressive=1 ;;
      *)
        zzd_error "unknown option: $arg" \
          "zzd clean [--list] [--dry-run] [--aggressive]"
        return 2
        ;;
    esac
  done

  _zzd_clean_report_free
  _zzd_clean_unused_versions "$mode"

  rows="$(_zzd_clean_commands)"
  _zzd_clean_rows _zzd_clean_command "$mode" "$rows"
  rows="$(_zzd_clean_directories)"
  _zzd_clean_rows _zzd_clean_directory "$mode" "$rows"

  if [ "$aggressive" -eq 1 ]; then
    rows="$(_zzd_clean_slow_commands)"
    _zzd_clean_rows _zzd_clean_command "$mode" "$rows"
    rows="$(_zzd_clean_slow_directories)"
    _zzd_clean_rows _zzd_clean_directory "$mode" "$rows"
  fi

  _zzd_clean_temporary "$mode"

  if [ "$mode" = "run" ]; then
    _zzd_clean_report_free
  fi

  _zzd_clean_report_held
}
