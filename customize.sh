#!/system/bin/sh
# 安装时执行一次：健康探测 -> 首次备份 -> 写 9 项并校验；被安装器 source 执行。
BASE_DIR=/data/adb/hyperos_prestart_off
BACKUP_DIR=$BASE_DIR/backup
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

say() { if command -v ui_print >/dev/null 2>&1; then ui_print "$*"; else printf '%s\n' "$*"; fi; }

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
  say "! 失败：resetprop 不可用或不支持 -P 持久属性读取，不降级 setprop，停手不写。"
  return 1
}

refresh_settings_ns() {
  _d=$(settings list "$1" 2>/dev/null) || return 1
  case "$1" in
    system) SETTINGS_DUMP_SYSTEM=$_d ;;
    global) SETTINGS_DUMP_GLOBAL=$_d ;;
    *) return 1 ;;
  esac
}

refresh_settings() { refresh_settings_ns system && refresh_settings_ns global; }

settings_lookup() {
  SET_STATE=NOT_EXIST; SET_VALUE=
  case "$1" in
    system) _dump=${SETTINGS_DUMP_SYSTEM:-} ;;
    global) _dump=${SETTINGS_DUMP_GLOBAL:-} ;;
    *) return 1 ;;
  esac
  # 兼容 per-user 0# 前缀显示格式，优先精确匹配裸键名，其次匹配 0# 前缀
  _m=$(printf '%s\n' "$_dump" | awk -v k="$2" '
    index($0, k"=") == 1 { exact = substr($0, length(k) + 2); has_exact = 1; exit }
    !has_pref && index($0, "0#"k"=") == 1 { pref = substr($0, length(k) + 4); has_pref = 1 }
    END {
      if (has_exact) printf "Y%s__E__", exact
      else if (has_pref) printf "Y%s__E__", pref
      else printf "N__E__"
    }')
  case "$_m" in Y*) _m=${_m#Y}; SET_STATE=VALUE; SET_VALUE=${_m%__E__} ;; N__E__) ;; *) return 1 ;; esac
}

capture_prop() {
  PROP_STATE=NOT_EXIST; PROP_VALUE=
  if [ -n "$PERSIST_FLAG" ]; then
    if PROP_VALUE=$("$RESETPROP_BIN" "$PERSIST_FLAG" "$1" 2>/dev/null); then PROP_STATE=VALUE; return 0; fi
    # setprop 写的 persist 属性可能不在 resetprop -P 持久存储视图内，getprop 有值即存在
    PROP_VALUE=$(getprop "$1" 2>/dev/null || true)
    [ -n "$PROP_VALUE" ] && PROP_STATE=VALUE || PROP_VALUE=
  else return 1; fi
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
  if [ -e "$_sb_f" ] || [ -L "$_sb_f" ]; then load_backup "$1" && return 0; say "! 失败：已有备份格式无效：$_sb_f"; return 1; fi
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
  settings put "$1" "$2" "$3" >/dev/null 2>&1 && refresh_settings_ns "$1" && settings_lookup "$1" "$2" && [ "$SET_STATE" = "VALUE" ] && [ "$SET_VALUE" = "$3" ]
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
    refresh_settings_ns "$1" && settings_lookup "$1" "$2" && [ "$SET_STATE" = "NOT_EXIST" ]
  else put_setting_verified "$1" "$2" "$BK_VALUE"; fi
}

rollback_written() {
  say "开始按备份回滚已写项："
  for _rspec in $1; do
    _rns=${_rspec%%:*}; _rk=${_rspec#*:}
    if [ ! -e "$BACKUP_DIR/$_rk" ] && [ ! -L "$BACKUP_DIR/$_rk" ]; then
      say "  回滚失败（无有效备份）：[$_rns] $_rk"; continue
    fi
    if [ "$_rns" = "prop" ]; then
      if restore_prop_bk "$_rk"; then say "  已回滚：[$_rns] $_rk"
      else say "  回滚失败：[$_rns] $_rk"; fi
    else
      if restore_setting_bk "$_rns" "$_rk"; then say "  已回滚：[$_rns] $_rk"
      else say "  回滚失败：[$_rns] $_rk"; fi
    fi
  done
}

main() {
  if [ "${BOOTMODE:-false}" != "true" ]; then
    say "! 本模块只允许在已开机状态下从管理器 App 内安装（未备份、未修改任何设置）。"
    command -v abort >/dev/null 2>&1 && abort "! 请进入系统后在管理器内安装。"; return 1
  fi
  if [ -n "${MODPATH:-}" ]; then
    if [ -f "${MODPATH}/action.sh" ]; then
      if command -v set_perm >/dev/null 2>&1; then set_perm "${MODPATH}/action.sh" 0 0 0755 2>/dev/null || chmod 0755 "${MODPATH}/action.sh" 2>/dev/null || true
      else chmod 0755 "${MODPATH}/action.sh" 2>/dev/null || true; fi
    fi
    # webroot 权限/SELinux 由 KernelSU 安装时自动设置（官方警告勿自设），此处不碰
  fi
  command -v getprop >/dev/null 2>&1 && [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] || { say "! 失败：sys.boot_completed 不为 1，未建备份、未修改设置；模块文件已保留。"; return 0; }
  command -v awk >/dev/null 2>&1 || { say "! 失败：找不到 awk，未建备份、未修改设置；模块文件已保留。"; return 0; }
  command -v settings >/dev/null 2>&1 && refresh_settings || { say "! 失败：settings list system/global 不可读，未建备份、未修改设置；模块文件已保留。"; return 0; }
  probe_resetprop || { say "! 失败：resetprop 不可用或不支持 -P，未建备份、未修改设置；模块文件已保留。"; return 0; }
  for _spec in $ALL_SPECS; do
    _k=${_spec#*:}
    if [ -e "$BACKUP_DIR/$_k" ] || [ -L "$BACKUP_DIR/$_k" ]; then
      load_backup "$_k" || { say "! 失败：已有备份无效（$BACKUP_DIR/$_k），停手未修改任何内容。"; return 0; }
    fi
  done
  [ ! -L "$BASE_DIR" ] && [ ! -L "$BACKUP_DIR" ] && mkdir -p "$BACKUP_DIR" && [ ! -L "$BACKUP_DIR" ] && chmod 700 "$BASE_DIR" "$BACKUP_DIR" 2>/dev/null || { say "! 失败：无法创建备份目录 $BACKUP_DIR，模块文件已保留。"; return 0; }
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    if [ "$_ns" = "prop" ]; then
      capture_prop "$_k" && save_backup "$_k" "$PROP_STATE" "$PROP_VALUE" || { say "! 失败：备份 $_k 失败，未修改系统设置。"; return 0; }
    else
      settings_lookup "$_ns" "$_k" && save_backup "$_k" "$SET_STATE" "$SET_VALUE" || { say "! 失败：备份 $_k 失败，未修改系统设置。"; return 0; }
    fi
  done
  _written=""; _fail=0
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    item_target "$_ns" "$_k" || { say "! 失败：未知配置项 $_spec"; _fail=1; break; }
    _tdisp=${TARGET:-空}
    if [ "$_ns" = "prop" ]; then capture_prop "$_k"; [ "$PROP_STATE" = "VALUE" ] && [ "$PROP_VALUE" = "$TARGET" ] || _written="${_written:+$_written }$_spec"
    else settings_lookup "$_ns" "$_k"; [ "$SET_STATE" = "VALUE" ] && [ "$SET_VALUE" = "$TARGET" ] || _written="${_written:+$_written }$_spec"; fi
    if [ "$_ns" = "prop" ]; then
      if set_prop_verified "$_k" "$TARGET"; then say "已写入并校验：[$_ns] $_k = $_tdisp"
      else say "! 失败：[$_ns] $_k 写入或读回校验失败。"; _fail=1; break; fi
    else
      if put_setting_verified "$_ns" "$_k" "$TARGET"; then say "已写入并校验：[$_ns] $_k = $_tdisp"
      else say "! 失败：[$_ns] $_k 写入或读回校验失败。"; _fail=1; break; fi
    fi
  done
  if [ "$_fail" -ne 0 ]; then
    rollback_written "$_written"
    say "! 安装配置未全部成功，模块文件已保留；可用 action.sh apply 重试或 action.sh restore 还原。"
    return 0
  fi
  if pm disable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider >/dev/null 2>&1; then say "已禁用 PowerKeeper 配置提供器（touch 预启动回写源头，真机实证）。"
  else say "! 警告：禁用 PowerKeeper 配置提供器失败，touch 配置可能被回写，可手动 apply 补写。"; fi
  say "完成：9 项配置已全部写入并读回校验通过，请重启一次生效。"
  say "提示：部分预设/白名单键值未在目标机型上完成代码级实证；若重启后出现异常，请在开机状态下运行 action.sh restore 还原。"
}

run_main() { _um=$(umask); umask 077; main; _rc=$?; umask "$_um"; return "$_rc"; }
run_main
