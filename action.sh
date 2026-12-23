#!/system/bin/sh
# 手动运维入口：默认/log 打印脱敏日志并提示 WebUI 复制，logtext 仅输出脱敏日志全文，apply 补写，restore 完整还原，status 只读查看。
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

refresh_settings_ns() {
  _d=$(settings list "$1" 2>/dev/null) || return 1
  case "$1" in
    system) SETTINGS_DUMP_SYSTEM=$_d ;;
    global) SETTINGS_DUMP_GLOBAL=$_d ;;
    *) return 1 ;;
  esac
}

refresh_settings() { refresh_settings_ns system && refresh_settings_ns global; }

probe_settings_ro() {
  SETTINGS_OK_SYSTEM=0; SETTINGS_OK_GLOBAL=0
  command -v settings >/dev/null 2>&1 || return 0
  refresh_settings_ns system && SETTINGS_OK_SYSTEM=1 || true
  refresh_settings_ns global && SETTINGS_OK_GLOBAL=1 || true
}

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

prop_desc() {
  _mode=${2:-raw}; _val=
  if [ -n "$PERSIST_FLAG" ]; then
    capture_prop "$1"
    if [ "$PROP_STATE" = "NOT_EXIST" ]; then printf '不存在'; return; fi
    _val=$PROP_VALUE
  elif command -v getprop >/dev/null 2>&1; then
    if _val=$(getprop "$1" 2>/dev/null); then
      if [ -z "$_val" ]; then printf '不存在或空(无resetprop)'; return; fi
    else printf '不可读'; return; fi
  else printf '不可读'; return; fi
  if [ "$_mode" = "log" ]; then
    case "$_val" in
      "") printf '空' ;;
      true|false) printf '%s' "$_val" ;;
      *) printf '其他值(长度%s)' "${#_val}" ;;
    esac
  else printf '%s' "${_val:-空}"; fi
}

bk_desc() {
  if [ ! -e "$BACKUP_DIR/$1" ] && [ ! -L "$BACKUP_DIR/$1" ]; then printf '缺失'
  elif load_backup "$1"; then printf '%s' "$BK_STATE"; else printf '无效'; fi
}

setting_desc() {
  _ns=$1; _sk=$2; _mode=${3:-raw}
  case "$_ns" in
    system) [ "${SETTINGS_OK_SYSTEM:-0}" -eq 1 ] || { printf '不可读'; return; } ;;
    global) [ "${SETTINGS_OK_GLOBAL:-0}" -eq 1 ] || { printf '不可读'; return; } ;;
    *) printf '不可读'; return ;;
  esac
  settings_lookup "$_ns" "$_sk" || { printf '不可读'; return; }
  if [ "$SET_STATE" = "NOT_EXIST" ]; then printf '不存在'; return; fi
  if [ "$_mode" = "log" ]; then
    case "$_sk" in
      touch_prestart_opt_config)
        if [ -z "$SET_VALUE" ]; then printf '空'
        elif [ "$SET_VALUE" = "$TOUCH_JSON" ]; then printf '等于目标JSON'
        else printf '其他值(长度%s)' "${#SET_VALUE}"; fi ;;
      settings_preload_feature)
        case "$SET_VALUE" in
          0|1) printf '%s' "$SET_VALUE" ;;
          *) printf '其他(长度%s)' "${#SET_VALUE}" ;;
        esac ;;
      preload_video_apps_white_list_pkg_name)
        if [ "$SET_VALUE" = "org.mitnc.sentinel" ]; then printf '等于哨兵值'
        elif [ -z "$SET_VALUE" ]; then printf '空'
        else printf '其他值(长度%s)' "${#SET_VALUE}"; fi ;;
      *) if [ -z "$SET_VALUE" ]; then printf '空'
        else printf '其他值(长度%s)' "${#SET_VALUE}"; fi ;;
    esac
  else printf '%s' "${SET_VALUE:-空}"; fi
}

require_health() {
  command -v getprop >/dev/null 2>&1 && [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] || { say "失败：sys.boot_completed 不为 1，停手不修改任何内容。"; return 1; }
  command -v awk >/dev/null 2>&1 || { say "失败：找不到 awk，停手不修改任何内容。"; return 1; }
  command -v settings >/dev/null 2>&1 && refresh_settings || { say "失败：settings list system/global 不可读，停手不修改任何内容。"; return 1; }
  SETTINGS_OK_SYSTEM=1; SETTINGS_OK_GLOBAL=1
}

do_logtext() {
  _sdir=$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd || dirname -- "$0")
  _ver=$(awk -F= '$1=="version"{sub(/\r$/,"");print $2;exit}' "$_sdir/module.prop" 2>/dev/null)
  _rel=$(getprop ro.build.version.release 2>/dev/null || true); _sdk=$(getprop ro.build.version.sdk 2>/dev/null || true)
  _hos=$(getprop ro.mi.os.version.name 2>/dev/null || true); [ -n "$_hos" ] || _hos=$(getprop ro.miui.ui.version.name 2>/dev/null || true)
  _boot=$(getprop sys.boot_completed 2>/dev/null || true)
  probe_resetprop quiet || true; probe_settings_ro
  if [ -n "$PERSIST_FLAG" ]; then _rp="可用"; else _rp="不可用"; fi
  _now=$(date '+%Y-%m-%d %H:%M:%S %z' 2>/dev/null || printf '未知')
  printf '模块版本: %s\nAndroid 版本: %s (SDK %s)\nHyperOS 版本: %s\nsys.boot_completed: %s\n' \
    "${_ver:-未知}" "${_rel:-未知}" "${_sdk:-未知}" "${_hos:-未知}" "${_boot:-未知}"
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    if [ "$_ns" = "prop" ]; then
      printf '%s: %s | 备份: %s\n' "$_k" "$(prop_desc "$_k" log)" "$(bk_desc "$_k")"
    else
      printf '%s (%s): %s | 备份: %s\n' "$_k" "$_ns" "$(setting_desc "$_ns" "$_k" log)" "$(bk_desc "$_k")"
    fi
  done
  printf 'resetprop 可用性: %s\n生成时间: %s\n' "$_rp" "$_now"
}

do_log() {
  do_logtext
  say "提示：请前往 KernelSU / APatch 模块 WebUI 页面点击按钮复制上方脱敏日志（Magisk 无 WebUI，已直接打印全文，不生成文件）。"
}

do_status() {
  probe_resetprop || true; probe_settings_ro
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    if [ "$_ns" = "prop" ]; then
      say "[$_ns] $_k = $(prop_desc "$_k" raw) | 备份: $(bk_desc "$_k")"
    else
      say "[$_ns] $_k = $(setting_desc "$_ns" "$_k" raw) | 备份: $(bk_desc "$_k")"
    fi
  done
}

do_apply() {
  require_health || return 1; probe_resetprop || { say "失败：resetprop 不可用或不支持 -P。"; return 1; }
  for _spec in $ALL_SPECS; do
    _k=${_spec#*:}
    if [ -e "$BACKUP_DIR/$_k" ] || [ -L "$BACKUP_DIR/$_k" ]; then
      load_backup "$_k" || { say "失败：已有备份无效（$BACKUP_DIR/$_k），停手不写入。"; return 1; }
    fi
  done
  _um=$(umask); umask 077
  [ ! -L "$BASE_DIR" ] && [ ! -L "$BACKUP_DIR" ] && mkdir -p "$BACKUP_DIR" && [ ! -L "$BACKUP_DIR" ] && chmod 700 "$BASE_DIR" "$BACKUP_DIR" 2>/dev/null || { umask "$_um"; say "失败：无法创建备份目录。"; return 1; }
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    if [ "$_ns" = "prop" ]; then
      capture_prop "$_k" && save_backup "$_k" "$PROP_STATE" "$PROP_VALUE" || { umask "$_um"; say "失败：补采备份 $_k 失败。"; return 1; }
    else
      settings_lookup "$_ns" "$_k" && save_backup "$_k" "$SET_STATE" "$SET_VALUE" || { umask "$_um"; say "失败：补采备份 $_k 失败。"; return 1; }
    fi
  done
  umask "$_um"; _written=""; _fail=0
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    item_target "$_ns" "$_k" || { say "失败：未知配置项 $_spec"; _fail=1; break; }
    _tdisp=${TARGET:-空}
    if [ "$_ns" = "prop" ]; then
      capture_prop "$_k"
      if [ "$PROP_STATE" = "VALUE" ] && [ "$PROP_VALUE" = "$TARGET" ]; then
        say "一致补写 [$_ns] $_k -> 目标 [$_tdisp]"
      else
        say "差异纠正 [$_ns] $_k（当前: $PROP_STATE）-> 目标 [$_tdisp]"
        _written="${_written:+$_written }$_spec"
      fi
      set_prop_verified "$_k" "$TARGET" || { say "失败：[$_ns] $_k 写入或读回校验失败。"; _fail=1; break; }
    else
      settings_lookup "$_ns" "$_k"
      if [ "$SET_STATE" = "VALUE" ] && [ "$SET_VALUE" = "$TARGET" ]; then
        say "一致补写 [$_ns] $_k -> 目标 [$_tdisp]"
      else
        say "差异纠正 [$_ns] $_k（当前: $SET_STATE）-> 目标 [$_tdisp]"
        _written="${_written:+$_written }$_spec"
      fi
      put_setting_verified "$_ns" "$_k" "$TARGET" || { say "失败：[$_ns] $_k 写入或读回校验失败。"; _fail=1; break; }
    fi
  done
  if [ "$_fail" -ne 0 ]; then
    say "开始回滚已写项到备份值："
    for _rspec in $_written; do
      _rns=${_rspec%%:*}; _rk=${_rspec#*:}
      if [ "$_rns" = "prop" ]; then
        restore_prop_bk "$_rk" && say "  已回滚：[$_rns] $_rk" || say "  回滚失败：[$_rns] $_rk"
      else
        restore_setting_bk "$_rns" "$_rk" && say "  已回滚：[$_rns] $_rk" || say "  回滚失败：[$_rns] $_rk"
      fi
    done
    return 1
  fi
  pm disable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider >/dev/null 2>&1 || say "警告：禁用 PowerKeeper 配置提供器失败，touch 可能被回写。"
  say "apply 完成：9 项均已写入并读回校验通过。"
}

do_restore() {
  require_health || return 1; probe_resetprop || { say "失败：resetprop 不可用或不支持 -P，备份保留。"; return 1; }
  for _spec in $ALL_SPECS; do
    _k=${_spec#*:}
    load_backup "$_k" || { say "失败：备份缺失或无效（$BACKUP_DIR/$_k），停手且备份保留。"; return 1; }
  done
  _fail=0
  for _spec in $ALL_SPECS; do
    _ns=${_spec%%:*}; _k=${_spec#*:}
    if [ "$_ns" = "prop" ]; then
      restore_prop_bk "$_k" && say "已还原并校验：[$_ns] $_k" || { say "失败：[$_ns] $_k 还原或校验失败。"; _fail=1; }
    else
      restore_setting_bk "$_ns" "$_k" && say "已还原并校验：[$_ns] $_k" || { say "失败：[$_ns] $_k 还原或校验失败。"; _fail=1; }
    fi
  done
  [ "$_fail" -eq 0 ] || { say "还原未全部成功，备份已保留。"; return 1; }
  _rm_fail=0
  for _spec in $ALL_SPECS; do
    _k=${_spec#*:}
    rm -f "$BACKUP_DIR/$_k" 2>/dev/null || _rm_fail=1
    if [ -e "$BACKUP_DIR/$_k" ] || [ -L "$BACKUP_DIR/$_k" ]; then _rm_fail=1; fi
  done
  if [ "$_rm_fail" -ne 0 ]; then
    say "失败：9 项原值已还原并校验，但删除备份文件失败（请手动清理 $BACKUP_DIR）。"
    return 1
  fi
  rmdir "$BACKUP_DIR" 2>/dev/null || true; rmdir "$BASE_DIR" 2>/dev/null || true
  pm enable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider >/dev/null 2>&1 && say "已恢复 PowerKeeper 配置提供器。" || say "警告：恢复 PowerKeeper 配置提供器失败，请手动 pm enable。"
  say "原值已全部还原，可以安全卸载"
}

case "${1:-}" in ""|log) do_log ;; logtext) do_logtext ;; apply) do_apply ;; restore) do_restore ;; status) do_status ;; *) say "用法: $0 [log|logtext|apply|restore|status]"; exit 2 ;; esac
