#!/system/bin/sh
# 卸载阶段运行（settings 不可用）：只用 resetprop 还原 6 属性并打印结果（不自动生成文件），3 个 settings 键留手动恢复命令，保留备份不删。
BASE_DIR=/data/adb/hyperos_prestart_off
BACKUP_DIR=$BASE_DIR/backup
ALL_SPECS="prop:persist.sys.prestart.proc
prop:persist.sys.preload.enable
prop:persist.sys.performance.appLaunchPreload.enable
prop:persist.sys.precache.enable
prop:persist.sys.app_dexfile_preload.enable
prop:persist.sys.art_startup_class_preload.enable
system:touch_prestart_opt_config
global:settings_preload_feature
global:preload_video_apps_white_list_pkg_name"

if [ -L "$BASE_DIR" ] || [ ! -d "$BACKUP_DIR" ] || [ -L "$BACKUP_DIR" ]; then
  printf '%s\n' "未发现备份目录 $BACKUP_DIR（若卸载前已运行 action.sh restore，属于正常情况），本次未修改系统设置。"
  exit 0
fi

umask 077
log() { printf '%s\n' "$*"; }

RESETPROP_BIN=$(command -v resetprop 2>/dev/null || true); PERSIST_FLAG=
[ -z "$RESETPROP_BIN" ] && [ -n "${MAGISKBIN:-}" ] && [ -x "${MAGISKBIN}/resetprop" ] && [ ! -d "${MAGISKBIN}/resetprop" ] && RESETPROP_BIN=${MAGISKBIN}/resetprop
if [ -z "$RESETPROP_BIN" ]; then
  for _p in /data/adb/magisk/resetprop /data/adb/ksu/bin/resetprop /data/adb/ap/bin/resetprop; do
    [ -x "$_p" ] && [ ! -d "$_p" ] && { RESETPROP_BIN=$_p; break; }
  done
fi
if [ -n "$RESETPROP_BIN" ] && "$RESETPROP_BIN" -P >/dev/null 2>&1; then
  PERSIST_FLAG=-P
else log "失败：resetprop 不可用或不支持 -P 持久属性读取，6 个属性均未自动还原。"; fi

load_backup() {
  BK_STATE=; BK_VALUE=; _f="$BACKUP_DIR/$1"
  [ -f "$_f" ] && [ ! -L "$_f" ] || return 1
  IFS= read -r BK_STATE < "$_f" || [ -n "$BK_STATE" ] || return 1
  _r=$(tail -n +2 "$_f"; printf '__E__') || return 1; BK_VALUE=${_r%__E__}
  case "$BK_STATE" in NOT_EXIST) [ -z "$BK_VALUE" ] ;; VALUE) return 0 ;; *) return 1 ;; esac
}

capture_prop() {
  PROP_STATE=NOT_EXIST; PROP_VALUE=
  if PROP_VALUE=$("$RESETPROP_BIN" "$PERSIST_FLAG" "$1" 2>/dev/null); then PROP_STATE=VALUE; else PROP_VALUE=; fi
}

for _spec in $ALL_SPECS; do
  _ns=${_spec%%:*}; _k=${_spec#*:}
  if [ "$_ns" = "prop" ]; then
    if [ -z "$PERSIST_FLAG" ]; then log "未还原 $_k：resetprop 持久属性读取不可用。"
    elif ! load_backup "$_k"; then log "未还原 $_k：备份缺失或格式无效。"
    elif [ "$BK_STATE" = "NOT_EXIST" ]; then
      capture_prop "$_k"
      if [ "$PROP_STATE" != "NOT_EXIST" ]; then
        if ! "$RESETPROP_BIN" -p --delete "$_k" >/dev/null 2>&1 || ! capture_prop "$_k"; then PROP_STATE=FAIL; fi
      fi
      if [ "$PROP_STATE" = "NOT_EXIST" ]; then log "已还原（删除）：$_k"
      else log "失败：删除或校验 $_k 失败。"; fi
    elif "$RESETPROP_BIN" -p "$_k" "$BK_VALUE" >/dev/null 2>&1 && capture_prop "$_k" && [ "$PROP_STATE" = "VALUE" ] && [ "$PROP_VALUE" = "$BK_VALUE" ]; then
      log "已还原并校验：$_k"
    else log "失败：还原或校验 $_k 失败。"; fi
  else
    if load_backup "$_k"; then
      if [ "$BK_STATE" = "NOT_EXIST" ]; then
        log "$_k ($_ns) 无法在卸载阶段还原（备份状态: NOT_EXIST）。开机后请手动执行："
        log "  settings delete $_ns $_k"
      else
        log "$_k ($_ns) 无法在卸载阶段还原（备份状态: VALUE，原值在 $BACKUP_DIR/$_k 第 2 行起）。开机后请手动执行："
        if _sq=$(printf '%s__E__' "$BK_VALUE" | sed "s/'/'\\\\''/g" 2>/dev/null); then _sq=${_sq%__E__}; else _sq=$BK_VALUE; fi
        log "  settings put $_ns $_k '$_sq'"
      fi
    else
      log "$_k ($_ns) 无法在卸载阶段还原；且其备份缺失或格式无效，无法自动恢复。"
    fi
  fi
done

pm enable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider >/dev/null 2>&1 && log "已恢复 PowerKeeper 配置提供器。" || log "警告：恢复 PowerKeeper 配置提供器失败，开机后请手动 pm enable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider。"
log "已保留备份目录 $BACKUP_DIR，未删除。"
log "提醒：正确卸载流程是卸载前先运行 sh /data/adb/modules/hyperos_prestart_off/action.sh restore。"
