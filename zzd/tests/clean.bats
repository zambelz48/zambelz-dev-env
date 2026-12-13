#!/usr/bin/env bats

setup() {
  load helpers
  zzd_test_setup
  for lib in log paths exec modules clean; do
    # shellcheck source=/dev/null
    . "$ZZD_ROOT/zzd/lib/$lib.sh"
  done
  zzd_log_init

  for cmd in npm pnpm yarn bun uv pip3 brew go lsof; do
    zzd_stub "$cmd" 0
  done

  stub_mise "node 22.1.0" "python 3.15.2"
  mkdir -p "$HOME/.gradle/caches/8" "$HOME/.cargo/registry/src/crate"
  _zzd_clean_temporary() { printf 'temporary %s\n' "$1"; }
  _zzd_clean_tools_are_current() { [ -z "${TOOLS_STALE:-}" ]; }
}

stub_mise() {
  zzd_stub_script mise <<EOF
case "\$*" in
  *"ls --prunable"*) printf '%s\n' "$1" "$2" ;;
  *) exit 0 ;;
esac
EOF
}

@test "clean empties caches and uninstalls unused tool versions" {
  run zzd_clean
  [ "$status" -eq 0 ]
  zzd_contains "$output" "CHANGED: uninstalled 2 unused tool versions" \
    "CHANGED: cleaned npm cache" "CHANGED: cleaned gradle caches" \
    "temporary run"
  zzd_calls mise | grep -qx -- "-C $HOME prune --tools --yes"
  [ "$(zzd_calls npm)" = "cache clean --force" ]
  [ -z "$(ls -A "$HOME/.gradle/caches")" ]
  [ -d "$HOME/.cargo/registry/src/crate" ]
}

@test "clean --list and --dry-run name everything and change nothing" {
  run zzd_clean --list
  [ "$status" -eq 0 ]
  zzd_contains "$output" "INFO: unused tool version: node@22.1.0" \
    "INFO: unused tool version: python@3.15.2" "INFO: npm cache" \
    "INFO: gradle caches:" "temporary list"

  run zzd_clean --dry-run
  [ "$status" -eq 0 ]
  zzd_contains "$output" "DRY-RUN: uninstall node@22.1.0" \
    "DRY-RUN: npm cache clean --force" \
    "DRY-RUN: empty $HOME/.gradle/caches" "temporary dry-run"

  [ -z "$(zzd_calls npm)" ]
  [ "$(zzd_calls mise | grep -c prune\ --)" -eq 0 ]
  [ -d "$HOME/.gradle/caches/8" ]
}

@test "clean --aggressive also clears the caches that are slow to rebuild" {
  run zzd_clean --aggressive
  [ "$status" -eq 0 ]
  zzd_contains "$output" "CHANGED: cleaned go module cache" \
    "CHANGED: cleaned cargo registry sources"
  [ ! -e "$HOME/.cargo/registry/src/crate" ]
}

@test "clean keeps unused versions while the tools still need them" {
  TOOLS_STALE=1 run zzd_clean
  [ "$status" -eq 0 ]
  zzd_contains "$output" "WARN: unused tool versions were kept" \
    "fix: zzd apply tools, then zzd clean"
  [ "$(zzd_calls mise | grep -c prune\ --)" -eq 0 ]
}

@test "clean reports a cache that could not be cleaned" {
  zzd_stub npm 1
  run zzd_clean
  [ "$status" -eq 0 ]
  zzd_contains "$output" "WARN: could not clean npm cache" \
    "fix: npm cache clean --force"
  [[ "$output" != *"CHANGED: cleaned npm cache"* ]] || false
}

@test "clean rejects an unknown option before touching anything" {
  run zzd_clean --everything
  [ "$status" -eq 2 ]
  zzd_contains "$output" "ERROR: unknown option: --everything"
  [ -z "$(zzd_calls npm)" ]
}
