#!/system/bin/sh
# customize/action 共用逻辑；uninstall 独立最小实现（卸载环境路径不可靠）。
BASE_DIR=/data/adb/hyperos_prestart_off
BACKUP_DIR=$BASE_DIR/backup
PROVIDER=com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider
TOUCH_JSON='{"featureDisable":false,"bgExceptionInterceptDisable":false,"touchDownPreStartBlackList":["disable_all_package"]}'
ALL_SPECS="prop:persist.sys.prestart.proc
prop:persist.sys.preload.enable
prop:persist.sys.performance.appLaunchPreload.enable
prop:persist.sys.precache.enable
prop:persist.sys.app_dexfile_preload.enable
prop:persist.sys.art_startup_class_preload.enable
system:touch_prestart_opt_config
global:settings_preload_feature
global:preload_video_apps_white_list_pkg_name"
say() { printf '%s\n' "$*"; }
item_target() {
  case "$1:$2" in
    prop:*) TARGET=false ;;
    system:touch_prestart_opt_config) TARGET=$TOUCH_JSON ;;
    global:settings_preload_feature) TARGET=0 ;;
    global:preload_video_apps_white_list_pkg_name) TARGET=org.mitnc.sentinel ;;
    *) return 1 ;;
  esac
}

probe_resetprop() {
  _quiet=${1:-}
  RESETPROP_BIN=$(command -v resetprop 2>/dev/null || true); PERSIST_FLAG=
  [ -z "$RESETPROP_BIN" ] && [ -n "${MAGISKBIN:-}" ] && [ -x "${MAGISKBIN}/resetprop" ] && [ ! -d "${MAGISKBIN}/resetprop" ] && RESETPROP_BIN=${MAGISKBIN}/resetprop
  if [ -z "$RESETPROP_BIN" ]; then
    for _p in /data/adb/magisk/resetprop /data/adb/ksu/bin/resetprop /data/adb/ap/bin/resetprop; do
      [ -x "$_p" ] && [ ! -d "$_p" ] && { RESETPROP_BIN=$_p; break; }
    done
  fi
  # 必须能只读持久存储（-P）才写：混读/setprop 分不清空值与不存在，会备份错三态
  if [ -n "$RESETPROP_BIN" ] && "$RESETPROP_BIN" -P >/dev/null 2>&1; then
    PERSIST_FLAG=-P; return 0
  fi
  [ "$_quiet" = "quiet" ] || say "失败：resetprop 不可用或不支持 -P 持久属性读取，不降级 setprop，停手不写。"
  return 1
}


settings_lookup() {
  SET_STATE=FAIL; SET_VALUE=
  _v=$(settings get "$1" "$2" 2>/dev/null) || return 1
  if [ "$_v" != "null" ]; then SET_STATE=VALUE; SET_VALUE=$_v; return 0; fi
  # get 的 null 分不清不存在与字面 null，仅此时 list 精确匹配
  _d=$(settings list "$1" 2>/dev/null) || return 1
  _m=$(printf '%s\n' "$_d" | awk -v k="$2" '
    index($0, k"=") == 1 { exact = substr($0, length(k) + 2); has_exact = 1; exit }
    !has_pref && index($0, "0#"k"=") == 1 { pref = substr($0, length(k) + 4); has_pref = 1 }
    END { if (has_exact) printf "Y%s__E__", exact; else if (has_pref) printf "Y%s__E__", pref; else printf "N__E__" }')
  case "$_m" in Y*) _m=${_m#Y}; SET_STATE=VALUE; SET_VALUE=${_m%__E__} ;; N__E__) SET_STATE=NOT_EXIST ;; *) return 1 ;; esac
}

capture_prop() {
  PROP_STATE=FAIL; PROP_VALUE=
  [ -n "$PERSIST_FLAG" ] || return 1
  if PROP_VALUE=$("$RESETPROP_BIN" "$PERSIST_FLAG" "$1" 2>/dev/null); then PROP_STATE=VALUE; return 0; fi
  # setprop 写的 persist 可能不在 -P 视图；getprop 本身失败才算读取失败，与不存在区分
  PROP_VALUE=$(getprop "$1" 2>/dev/null) || { PROP_VALUE=; return 1; }
  if [ -n "$PROP_VALUE" ]; then PROP_STATE=VALUE; else PROP_STATE=NOT_EXIST; PROP_VALUE=; fi
}

provider_state() {
  PROVIDER_STATE=FAIL
  _d=$(dumpsys package com.miui.powerkeeper 2>/dev/null) || return 1
  [ -n "$_d" ] || return 1
  _s=$(printf '%s\n' "$_d" | awk '
    /disabledComponents:/ { sec="D"; next }
    /enabledComponents:/ { sec="E"; next }
    /^[A-Za-z]/ { sec="" }
    sec && index($0, "PowerKeeperConfigureProvider") { print sec; exit }')
  case "$_s" in D) PROVIDER_STATE=DISABLED ;; E) PROVIDER_STATE=ENABLED ;; *) PROVIDER_STATE=ENABLED ;; esac
}

backup_provider() {
  if [ -e "$BACKUP_DIR/provider_state" ] || [ -L "$BACKUP_DIR/provider_state" ]; then
    load_backup provider_state && case "$BK_VALUE" in ENABLED|DISABLED|UNKNOWN) return 0 ;; *) return 1 ;; esac
  fi
  # 旧版已装过（9 项备份在而无 provider 备份）：当前状态可能已被模块禁用，原状态记 UNKNOWN
  if [ -e "$BACKUP_DIR/persist.sys.prestart.proc" ]; then save_backup provider_state VALUE UNKNOWN; return; fi
  provider_state || return 1
  save_backup provider_state VALUE "$PROVIDER_STATE"
}

disable_provider() {
  backup_provider || { say "警告：无法备份 PowerKeeper 提供器原始状态，未禁用，touch 可能被回写。"; return 1; }
  pm disable "$PROVIDER" >/dev/null 2>&1 && provider_state && [ "$PROVIDER_STATE" = "DISABLED" ]
}

restore_provider() {
  if ! load_backup provider_state; then
    pm enable "$PROVIDER" >/dev/null 2>&1 && provider_state && [ "$PROVIDER_STATE" = "ENABLED" ] || return 1
    say "警告：无 provider 原始状态备份，已按默认启用恢复。"; return 0
  fi
  case "$BK_VALUE" in
    DISABLED) pm disable "$PROVIDER" >/dev/null 2>&1 ;;
    ENABLED|UNKNOWN) pm enable "$PROVIDER" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac || return 1
  provider_state || return 1
  case "$BK_VALUE" in DISABLED) [ "$PROVIDER_STATE" = "DISABLED" ] ;; *) [ "$PROVIDER_STATE" = "ENABLED" ] ;; esac
}

load_backup() {
  BK_STATE=; BK_VALUE=; _f="$BACKUP_DIR/$1"
  [ -f "$_f" ] && [ ! -L "$_f" ] || return 1
  IFS= read -r BK_STATE < "$_f" || [ -n "$BK_STATE" ] || return 1
  _r=$(tail -n +2 "$_f"; printf '__E__') || return 1; BK_VALUE=${_r%__E__}
  case "$BK_STATE" in NOT_EXIST) [ -z "$BK_VALUE" ] ;; VALUE) return 0 ;; *) return 1 ;; esac
}

save_backup() {
  _sb_f="$BACKUP_DIR/$1"; _sb_t="$BACKUP_DIR/.$1.$$"
  if [ -e "$_sb_f" ] || [ -L "$_sb_f" ]; then load_backup "$1" && return 0; say "失败：已有备份格式无效：$_sb_f"; return 1; fi
  printf '%s\n' "$2" > "$_sb_t" || { rm -f "$_sb_t"; return 1; }
  if [ "$2" = "VALUE" ] && [ -n "${3:-}" ]; then printf '%s' "$3" >> "$_sb_t" || { rm -f "$_sb_t"; return 1; }; fi
  chmod 600 "$_sb_t" 2>/dev/null || true; mv "$_sb_t" "$_sb_f" || { rm -f "$_sb_t"; return 1; }
}

set_prop_verified() {
  if [ -n "$PERSIST_FLAG" ]; then
    "$RESETPROP_BIN" -p "$1" "$2" >/dev/null 2>&1 && capture_prop "$1" && [ "$PROP_STATE" = "VALUE" ] && [ "$PROP_VALUE" = "$2" ]
  else return 1; fi
}

put_setting_verified() {
  settings put "$1" "$2" "$3" >/dev/null 2>&1 && settings_lookup "$1" "$2" && [ "$SET_STATE" = "VALUE" ] && [ "$SET_VALUE" = "$3" ]
}

restore_prop_bk() {
  load_backup "$1" || return 1
  if [ "$BK_STATE" = "NOT_EXIST" ]; then
    [ -n "$PERSIST_FLAG" ] || return 1
    capture_prop "$1"
    if [ "$PROP_STATE" != "NOT_EXIST" ]; then
      if ! "$RESETPROP_BIN" -p --delete "$1" >/dev/null 2>&1 || ! capture_prop "$1"; then PROP_STATE=FAIL; fi
    fi
    [ "$PROP_STATE" = "NOT_EXIST" ]
  else set_prop_verified "$1" "$BK_VALUE"; fi
}

restore_setting_bk() {
  load_backup "$2" || return 1
  if [ "$BK_STATE" = "NOT_EXIST" ]; then
    settings_lookup "$1" "$2" || return 1
    [ "$SET_STATE" = "NOT_EXIST" ] && return 0
    settings delete "$1" "$2" >/dev/null 2>&1 || true
    settings_lookup "$1" "$2" && [ "$SET_STATE" = "NOT_EXIST" ]
  else put_setting_verified "$1" "$2" "$BK_VALUE"; fi
}

