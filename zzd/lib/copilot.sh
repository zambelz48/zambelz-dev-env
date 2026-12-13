# shellcheck shell=bash

_zzd_settings_file() {
  printf '%s/settings' "${ZZD_STATE_DIR:?}"
}

_zzd_copilot_enabled() {
  local file
  file="$(_zzd_settings_file)"
  ! grep -qx 'ENABLE_GH_COPILOT=0' "$file" 2>/dev/null
}

_zzd_copilot_save() {
  local file
  file="$(_zzd_settings_file)"

  if ! mkdir -p "${file%/*}" ||
    ! printf 'ENABLE_GH_COPILOT=%s\n' "$1" >"$file"; then
    zzd_error "cannot write $file"
    return 1
  fi
}

_zzd_copilot_status() {
  if _zzd_copilot_enabled; then
    zzd_info "Copilot is enabled in Neovim"
  else
    zzd_info "Copilot is disabled in Neovim"
  fi
}

zzd_copilot() {
  case "$*" in
    '')
      _zzd_copilot_status
      ;;
    enable)
      _zzd_copilot_save 1 || return 1
      zzd_ok "Copilot is enabled the next time Neovim starts"
      ;;
    disable)
      _zzd_copilot_save 0 || return 1
      zzd_ok "Copilot is disabled the next time Neovim starts"
      ;;
    *)
      zzd_error "unknown argument: $*" "zzd copilot [enable|disable]"
      return 2
      ;;
  esac
}
