#!/usr/bin/env bats

setup() {
  load helpers
  zzd_test_setup
  ZZD="$ZZD_ROOT/zzd/bin/zzd"
}

neovim_sees() {
  mise -C "$ZZD_ROOT" exec -- nvim -l /dev/stdin <<EOF 2>&1
package.path = '$ZZD_ROOT/neovim/lua/?.lua;' .. package.path
print(require('utils').copilot_enabled())
EOF
}

@test "copilot is enabled until it is disabled" {
  run "$ZZD" copilot
  [ "$status" -eq 0 ]
  zzd_contains "$output" "INFO: Copilot is enabled in Neovim"
  [ ! -e "$ZZD_STATE_DIR/settings" ]
}

@test "copilot disable and enable are saved and shown" {
  run "$ZZD" copilot disable
  [ "$status" -eq 0 ]
  [ "$(cat "$ZZD_STATE_DIR/settings")" = "ENABLE_GH_COPILOT=0" ]
  run "$ZZD" copilot
  zzd_contains "$output" "INFO: Copilot is disabled in Neovim"

  run "$ZZD" copilot enable
  [ "$status" -eq 0 ]
  [ "$(cat "$ZZD_STATE_DIR/settings")" = "ENABLE_GH_COPILOT=1" ]
  run "$ZZD" copilot
  zzd_contains "$output" "INFO: Copilot is enabled in Neovim"
}

@test "neovim reads the saved copilot setting" {
  [ "$(neovim_sees)" = "true" ]
  "$ZZD" copilot disable
  [ "$(neovim_sees)" = "false" ]
  "$ZZD" copilot enable
  [ "$(neovim_sees)" = "true" ]
}

@test "copilot rejects another argument and changes nothing" {
  run "$ZZD" copilot toggle
  [ "$status" -eq 2 ]
  zzd_contains "$output" "ERROR: unknown argument: toggle" \
    "fix: zzd copilot [enable|disable]"
  [ ! -e "$ZZD_STATE_DIR/settings" ]
}
