# HyperOS 关闭预加载（安全版 v1.4）规格

作者：HeisenbergSerein | 酷安@郝酷。目标基线 Xiaomi HyperOS 4.0.100.1 / Android 17 SDK 37，极致省电优先于启动速度。自己重写，MITNC。
零自启动零常驻零联网：无 service/post-fs/boot-completed/system.prop/overlay/sepolicy，不改系统文件；安装时一次性写入，不依赖西米露。
写入 9 项：6 persist 属性 false（prestart.proc / preload.enable / performance.appLaunchPreload.enable / precache.enable / app_dexfile_preload.enable / art_startup_class_preload.enable）+ system touch_prestart_opt_config 目标 JSON（featureDisable:false + disable_all_package，有先例格式）+ global settings_preload_feature=0 + global preload_video_apps_white_list_pkg_name=org.mitnc.sentinel（哨兵占位，真机重启守住）。
不动：dexpreload cores、precache appstrs/number、prestart.feedback、回顶名单、原生 PageCache/Zygote/ART boot image/Pinner/Cached Freezer。
备份模块外 /data/adb/hyperos_prestart_off/backup/，三态（NOT_EXIST/VALUE含空值）、已有不覆盖、无效停手；必须 resetprop -P 只读持久存储才写，不降级 setprop；写后读回校验、失败回滚、不假成功；只允许开机后管理器内安装，recovery 拒绝（settings/resetprop 在 recovery 不可用且无法备份三态）。
日志脱敏：action logtext 只报摘要（属性 true/false/空/不存在/其他值长度；touch 等于目标JSON/其他值长度；白名单只报长度），不含包名/序列号/账号/IP/fingerprint；不自动生成任何文件。复制走 KernelSU/APatch WebUI 前台按钮（navigator.clipboard，降级 execCommand，再失败长按手动选）；Magisk 无 WebUI 降级打印全文。action 子命令 log/logtext/apply/restore/status，WebUI 不放 apply/restore 防误触。
restore 还原 9 项并校验后删备份（删失败不假成功）；uninstall 只还原 6 属性、3 settings 键打印手动恢复命令、保留备份、不生成文件；已 restore 后卸载不重建目录。
云控开启会回写 touch 配置（真机实证约 5 分钟），零常驻不对抗，属性层为主路，apply 手动补写。禁用模块不会自动撤销已写持久值。
未真机实证：各键在 HyperOS 4.0.100.1 的行为层语义、featureDisable 字段、WebUI 剪贴板在真机 WebView 的用户手势时效。配置层跨重启保留已真机实证（v1.1 三属性+touch）。


v1.3：安装/apply 时 pm disable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider（touch 回写源头，真机实证重启守住，电量/性能无异常）；restore/卸载 pm enable 恢复。修日志属性误报（resetprop -P 读不到 setprop 写的 persist 属性时回退 getprop）；修 apply/安装回滚误删已达标项（只回滚本次实际改动的项）。视频白名单 preload_video_apps_white_list_pkg_name 由 com.android.phone 主进程回写，无可单独禁用的组件（云备份服务/运营商接收器实测均非源头），未堵，如实标注；不碰通话录音。

v1.4：视频白名单 preload_video_apps_white_list_pkg_name 目标值改哨兵占位 org.mitnc.sentinel（真机实证：写入后重启守住，dumpsys pkg:root、default 仍抖音；空串会被 com.android.phone 回写抖音，哨兵语法像包名且未安装，消费者忽略不存在包名）。install/apply 写入哨兵，restore/uninstall 还原备份原值，log 显示等于哨兵值。不碰通话录音。
