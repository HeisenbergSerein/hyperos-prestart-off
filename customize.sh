#!/system/bin/sh
# 安装时执行一次：健康探测 -> 首次备份 -> 写 9 项并校验；被安装器 source 执行。
if [ -n "${MODPATH:-}" ] && [ -f "${MODPATH}/common.sh" ]; then . "${MODPATH}/common.sh"
else printf '%s\n' "! 失败：common.sh 缺失，未修改任何设置。"; return 1 2>/dev/null || exit 1; fi
say() { if command -v ui_print >/dev/null 2>&1; then ui_print "$*"; else printf '%s\n' "$*"; fi; }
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
  command -v settings >/dev/null 2>&1 && settings get global settings_preload_feature >/dev/null 2>&1 || { say "! 失败：settings 不可读，未建备份、未修改设置；模块文件已保留。"; return 0; }
  probe_resetprop || { say "! 失败：resetprop 不可用或不支持 -P，未建备份、未修改设置；模块文件已保留。"; return 0; }
  for _spec in $ALL_SPECS; do
    _k=${_spec#*:}
    if [ -e "$BACKUP_DIR/$_k" ] || [ -L "$BACKUP_DIR/$_k" ]; then
      load_backup "$_k" || { say "! 失败：已有备份无效（$BACKUP_DIR/$_k），停手未修改任何内容。"; return 0; }
    fi
  done
  [ ! -L "$BASE_DIR" ] && [ ! -L "$BACKUP_DIR" ] && mkdir -p "$BACKUP_DIR" && [ ! -L "$BACKUP_DIR" ] && chmod 700 "$BASE_DIR" "$BACKUP_DIR" 2>/dev/null || { say "! 失败：无法创建备份目录 $BACKUP_DIR，模块文件已保留。"; return 0; }
  backup_provider || say "! 警告：provider 原始状态备份失败，将不禁用 provider。"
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
    if [ "$_ns" = "prop" ]; then capture_prop "$_k" || { say "! 失败：[$_ns] $_k 读取失败。"; _fail=1; break; }
      if [ "$PROP_STATE" = "VALUE" ] && [ "$PROP_VALUE" = "$TARGET" ]; then say "已一致跳过：[$_ns] $_k"; continue; fi
    else settings_lookup "$_ns" "$_k" || { say "! 失败：[$_ns] $_k 读取失败。"; _fail=1; break; }
      if [ "$SET_STATE" = "VALUE" ] && [ "$SET_VALUE" = "$TARGET" ]; then say "已一致跳过：[$_ns] $_k"; continue; fi; fi
    _written="${_written:+$_written }$_spec"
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
  if disable_provider; then say "已禁用 PowerKeeper 配置提供器（touch 预启动回写源头，真机实证）。"
  else say "! 警告：禁用 PowerKeeper 配置提供器失败，touch 配置可能被回写，可手动 apply 补写。"; fi
  say "完成：9 项配置已全部写入并读回校验通过，请重启一次生效。"
  say "提示：部分预设/白名单键值未在目标机型上完成代码级实证；若重启后出现异常，请在开机状态下运行 action.sh restore 还原。"
}

run_main() { _um=$(umask); umask 077; main; _rc=$?; umask "$_um"; return "$_rc"; }
run_main
