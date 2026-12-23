# HyperOS 关闭预加载（零常驻 v1.7）

作者：HeisenbergSerein | 酷安@郝酷。目标基线：Xiaomi HyperOS 4.0.100.1 / Android 17（SDK 37）；极致省电优先于启动速度。不同 ROM 的键语义可能不同，见诚实声明。

## 先看这里：卸载前先还原

**卸载模块前，请先在手机已完全开机的状态下，到终端执行一次还原命令（注意：在管理器里打开 WebUI 或点 action 是“读取/复制脱敏日志”，不是还原，千万别点错）：**

```sh
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh restore'
```

等屏幕上打印出**「原值已全部还原，可以安全卸载」**后，再去 KernelSU / APatch / Magisk 管理器里卸载模块并重启。

为什么这么要求？因为管理器卸载模块时运行 `uninstall.sh` 处于系统尚未完整启动的早期阶段，此时 `settings` 数据库还不可用，卸载脚本只能还原 **6 个系统属性**，**无法自动还原 3 个 `settings` 键**（`touch_prestart_opt_config`、`settings_preload_feature`、`preload_video_apps_white_list_pkg_name`）。提前用 `restore` 可以一次性把 **9 项** 全部还原并清理本次备份。

---

## 这是什么

这是一个面向已 Root（KernelSU / APatch / Magisk，HyperOS 环境）用户的精简模块，用于关闭 HyperOS 的应用预加载、预缓存与代码预加载相关开关。

本模块遵循**零自启动、零后台常驻、零联网**原则，且**不依赖西米露**等任何 Xposed / LSPosed 模块或外部控制 App，纯通过**系统属性层（主路）**与 **Android `settings` 数据库**一次性写入：

- 不包含任何开机自启脚本（无 `service.sh` / `post-fs-data.sh` / `system.prop`），也没有闹钟、轮询、后台进程或联网行为。
- 仅在以下入口由你或管理器触发一次即结束：
  1. `customize.sh`：安装模块时运行一次。
  2. `action.sh`：你在终端手动调用，或在管理器点击 action / 打开 WebUI 时运行。
  3. `webroot/index.html`：KernelSU / APatch 前台 WebUI 只读页面（单文件内联实现，无外部资源无联网）。
  4. `uninstall.sh`：在管理器点击卸载模块时运行（仅恢复 6 个属性，并对 3 个 `settings` 键留存手动恢复命令）。

---

## 只改这 9 项及目标值（与不动名单）

本模块**只读取、备份、修改、还原以下 9 项**：

### A. 6 个 `persist.*` 持久属性（均写入 `false`）

1. `persist.sys.prestart.proc` → `false`
2. `persist.sys.preload.enable` → `false`
3. `persist.sys.performance.appLaunchPreload.enable` → `false`
4. `persist.sys.precache.enable` → `false`
5. `persist.sys.app_dexfile_preload.enable` → `false`
6. `persist.sys.art_startup_class_preload.enable` → `false`

### B. `settings system`（1 项）

7. `touch_prestart_opt_config` → 标准 JSON：

```json
{"featureDisable":false,"bgExceptionInterceptDisable":false,"touchDownPreStartBlackList":["disable_all_package"]}
```

- **关于 `featureDisable:false` 的取值依据**：真机云控回写值与既有 Prestart Only 模块都是 `featureDisable:false` + 黑名单格式，说明该字段不是总开关、黑名单才是拦截名单；`disable_all_package` 为全包哨兵。v1.1 曾写 `true`（字面像禁用但无实证），v1.3 改回有先例的 `false` + 全包哨兵。运行时语义仍未代码级实证，见诚实声明。

### C. `settings global`（2 项）

8. `settings_preload_feature` → `0`
   - 实机 `settings list global` 可能显示为带 per-user 前缀的 `0#settings_preload_feature=1`。本模块在 `lookup` 时兼容有/无 `0#` 前缀（优先精确匹配裸键名，其次匹配 `0#`），而在 `settings put` / `settings delete` 时统一使用裸键名 `settings_preload_feature`。
9. `preload_video_apps_white_list_pkg_name` → **写哨兵值 `org.mitnc.sentinel`**
   - **哨兵占位理由**：空串会被 com.android.phone 主进程回写抖音包名（真机实证）；写入语法像包名但未安装的 `org.mitnc.sentinel` 后重启守住（dumpsys pkg:root、default 仍抖音），消费者忽略不存在的包名。原值完整备份，restore 精确还原。

### 明确不动的项目

以下参数与名单**完全不读取、不修改、不删除**：
- `dexpreload cores` 相关参数（只是预加载的 CPU 调度参数，不是开关；关掉 dex 预加载后它自然无事可做，改它反而可能影响正常编译调度）
- `precache appstrs` 应用名单与 `precache.number`（`precache.enable=false` 已是主开关；清名单/改 number 可能触发系统回填默认名单，收益不确定，故不动）
- 安卓原生机制：Page Cache、Zygote、ART boot image、Pinner、Cached Freezer（不是小米预加载，关掉只会更耗电更慢）
- `prestart.feedback`
- 回顶名单

每次写入后都会立即读回校验（属性读持久存储，settings 重新拉取 `settings list system` / `settings list global` 比对），校验不通过不算成功；如果安装或补写过程中途失败，会自动把本次已写项全部回滚到备份原值并逐项报告结果。

---

## 逐键作用与风险说明

| 配置项 | 目标值 | 作用说明与已知风险 |
| --- | --- | --- |
| `persist.sys.prestart.proc` | `false` | 应用进程预启动总开关（属性层主路核心项）。 |
| `persist.sys.preload.enable` | `false` | 通用应用预加载开关（未核实猜测键；若未知 ROM 上同名异义可能引发非预期行为）。 |
| `persist.sys.performance.appLaunchPreload.enable` | `false` | 应用启动预加载开关（未核实猜测键；风险同上）。 |
| `persist.sys.precache.enable` | `false` | 常用应用预驻留/预缓存开关。**风险**：关闭后常用应用不再提前预驻留内存，可能降低冷启动命中率或使常用应用切换略慢。 |
| `persist.sys.app_dexfile_preload.enable` | `false` | 应用 DEX 文件代码预加载开关。**风险**：关闭后冷启动阶段不再预加载 DEX，部分应用**冷启动可能变慢**。 |
| `persist.sys.art_startup_class_preload.enable` | `false` | ART 启动类代码预加载开关。**风险**：关闭后部分应用**冷启动可能变慢**，且应用安装/更新后的**首次启动编译或类加载耗时可能增加**。 |
| `system / touch_prestart_opt_config` | 禁用 JSON | 触屏按下预启动配置；开启云控时会被系统回写（实证 5 分钟内改回），且 `featureDisable` 运行时语义未在代码级实证。 |
| `global / settings_preload_feature` | `0` | **语义未真机实证**（仅观察到实机存在 `0#settings_preload_feature=1`）；写 `0` 关闭后影响边界尚待观察。 |
| `global / preload_video_apps_white_list_pkg_name` | `org.mitnc.sentinel` | 视频预加载白名单哨兵占位；真机实证重启守住，空串会被回写抖音。 |

### 省电净效应（不夸大）

- **预缓存/预启动类**（precache、prestart、preload、appLaunchPreload、touch 配置、settings_preload_feature、视频白名单）：关掉减少的是闲置时预拉起进程、驻留内存与后台唤醒，待机与轻用场景预期省电；幅度取决于原名单应用活跃度，以整夜实测为准。
- **代码预加载类**（app_dexfile_preload、art_startup_class_preload）：关掉省的是后台预读/预热的 CPU 与 I/O，但冷启动时类加载与编译工作会挪到启动瞬间，单次冷启动 CPU 峰值可能更高、更慢。频繁冷启动重型应用的用户净效应可能接近零甚至略亏；以极致省电优先、能接受冷启动变慢为前提全关。
- 本模块不加任何常驻杀进程/轮询来「省电」——常驻本身就耗电且违背零常驻。

---

## 原理、云控与禁用模块提示

- **属性层为主路、不依赖西米露**：6 个 `persist.*` 属性直接通过 `resetprop -p` 写入持久存储（必须有支持 `-P` 只读持久存储的 `resetprop` 才写；找不到或不支持就停手不写，不降级 `setprop`——`setprop`/`getprop` 分不清空值与不存在，会备份错原值），无需西米露或任何挂钩框架。
- **云控开启会回写 `touch_prestart_opt_config`**：真机实证当系统云控开启时，系统会在 **5 分钟内** 将 `touch_prestart_opt_config` 改回云控值（`featureDisable:false` + `.mi` 包名黑名单）。因为本模块零后台常驻，不会周期性对抗云控；如被改回，可按需手动运行 `action.sh apply` 重新补写，或仅依赖属性层主路。
- **禁用模块不会自动撤销已写持久值**：由于配置写入了持久化属性存储与 `Settings.System` / `Settings.Global`（而非 `system.prop` 临时挂载），**仅在管理器中禁用模块或进入安全模式不会自动撤回这 9 项持久值**。需要撤销请务必在已开机状态下运行 `action.sh restore`。

---

## 安装步骤

1. 确认手机已经**正常开机进入桌面**，Root 权限与模块管理器工作正常。
2. 打开 KernelSU / APatch / Magisk 管理器，从本地选择本模块安装包刷入。
   - **不要在 Recovery 模式下刷入**：安装脚本检测到非开机模式会直接拒绝并退出，不会建备份也不会改任何设置。
3. 观察安装输出：
   - 正常情况下会看到 9 项逐一写入并读回校验通过，以及「请重启一次生效」的提示。
   - 如果因系统未启动好或单项写入失败未完成，已写项会自动回滚，模块文件会保留（不会强行删模块），方便你按提示用 `action.sh apply` 重试或 `action.sh restore` 还原。
4. 安装完成后**重启手机一次**，让系统服务重新读取持久配置。

---

## WebUI 复制用法与 action 五个用法

### 1. WebUI 一键查看与复制脱敏日志（KernelSU / APatch 推荐）

在 KernelSU 或 APatch 管理器中点击本模块卡片的 **WebUI** 按钮打开前台页面（`webroot/index.html`）：

- 页面打开时不自动执行任何命令；点按钮才通过 `ksu.exec` 执行 `action.sh logtext` 显示当前 9 项脱敏状态并复制。
- 为防止误触，页面**不提供 `apply` / `restore` / `status` 按钮**，只保留日志读取与复制功能。
- 点击「**获取并复制脱敏日志**」后，页面会刷新日志并依次尝试：
  1. `navigator.clipboard.writeText(...)`
  2. 失败则降级创建临时 `textarea` + `document.execCommand('copy')`
  3. 若两者均失败，如实提示失败原因，用户可直接**长按下方日志区域全选并手动复制**（或点击临时出现的同步重试按钮）。
- `ksu.exec` 同时兼容官方回调式 `ksu.exec(cmd, '{}', callbackName)` 与 APatch 可能返回的 Promise / 裸字符串形式。

### 2. 无参 / `log`（终端与 Magisk 降级打印）

在终端执行（或在管理器点击 action）：

```sh
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh'
# 或
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh log'
```

- **不自动生成任何文件**：已彻底移除 `/sdcard/Download` 写文件兜底与真机已证不可用的 `cmd clipboard` 代码。
- 运行后仅直接在屏幕打印脱敏日志全文，并提示 KernelSU / APatch 用户前往 WebUI 一键复制；**Magisk 用户因无 WebUI，直接降级为在当前页面/终端打印脱敏日志全文，不写文件**。

### 3. `logtext`（供 WebUI 调用的纯日志输出）

```sh
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh logtext'
```

只输出脱敏诊断日志全文（无附加提示语），供 `webroot/index.html` 通过 `ksu.exec` 抓取展示与复制。脱敏规则如下（**绝不包含序列号、IMEI、包名名单或任何备份原值**）：
- 6 个 `persist.*` 属性：只报 `true` / `false` / `空` / `不存在` / `不存在或空(无resetprop)` / `其他值(长度N)` / `不可读`
- `touch_prestart_opt_config`：只报 `等于目标JSON` / `不存在` / `空` / `其他值(长度N)` / `不可读`
- `settings_preload_feature`：只报 `0` / `1` / `不存在` / `其他(长度N)` / `不可读`
- `preload_video_apps_white_list_pkg_name`：只报 `等于哨兵值` / `空` / `不存在` / `其他值(长度N)` / `不可读`

### 4. 云控改回后补写：`apply`

```sh
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh apply'
```

用于发现配置被云控或系统改回后重新补写 9 项：先检查开机与 `system`/`global` 可读性，如有缺失备份先补采（已有有效备份绝不覆盖），再在本地屏幕打印当前原文与目标值对比（`一致补写` / `差异纠正`），逐项写入并读回校验；任一步失败会按备份回滚本次已写项。

### 5. 卸载前完整还原：`restore` 与只读排查 `status`

```sh
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh restore'
su -c 'sh /data/adb/modules/hyperos_prestart_off/action.sh status'
```

- `restore`：要求系统已启动（`sys.boot_completed=1`）、`settings`（`system` 与 `global`）可读且 **9 项备份全部有效**。逐项还原到安装前原状（原不存在则删除，原有值按原值写回包括空值与字面 `"null"`）并读回校验。全部校验通过后逐一删除 9 个备份文件并确认删除成功（删备份失败明确返回错误，绝不假报“可以安全卸载”），最后才清理空目录。
- `status`：纯只读检查，在本地屏幕打印 9 项当前原文（区分不存在与空值，兼容 `0#` 前缀）与各自备份状态（`NOT_EXIST` / `VALUE` / `缺失` / `无效`）。

---

## 卸载与备份目录说明

- 首次备份存放在模块目录之外的 **`/data/adb/hyperos_prestart_off/backup/`**（目录权限 `700`，文件权限 `600`），升级或重刷模块不会丢失初始原值。
- **不要随手删除 `/data/adb/hyperos_prestart_off/`**：删掉它等于删掉初始原值，后续 `restore` 与卸载钩子都将因缺少备份而停手。
- **已跑过 `restore` 再卸载**：`uninstall.sh` 检测到备份目录不存在时直接提示正常退出，不改系统设置，也**不会重建 `/data/adb/hyperos_prestart_off/` 目录**或写任何文件。
- **未跑 `restore` 直接卸载**：只要备份目录仍存在，`uninstall.sh` 仅用 `resetprop` 还原 **6 个属性**并读回校验；保留备份目录不删，并在卸载输出中打印结果以及 **3 个 `settings` 键按正确命名空间（`system` / `global`）的手动恢复命令**（不自动生成任何日志文件；备份保留，开机后照命令手动执行即可）。

---

## 诚实声明与未验证边界

- **目标值真机实证边界**：
  - `touch_prestart_opt_config` 的 `featureDisable` 等字段语义未在目标系统完成源码/字节码级或真实拦截行为实证；云控开启后真机实证在 5 分钟内会改回该键。
  - `persist.sys.preload.enable`、`persist.sys.performance.appLaunchPreload.enable`、`settings_preload_feature`（写 `0`）、`preload_video_apps_white_list_pkg_name`（写哨兵 `org.mitnc.sentinel`）的具体运行时语义均未真机实证。
  - 在未知 ROM 若恰好存在同名异义开关，或 `SettingsProvider` 拒绝写入，写后读回校验将按真实结果拦停并回滚，不保证在所有系统版本上一定产生关闭预加载效果。
- **环境边界**：WebUI 在真实 KernelSU / APatch 客户端 WebView 中的交互与剪贴板行为受限于真机系统 WebView 版本与用户手势时效策略，需在目标设备管理器中实测确认。

---

## 自己验证方法

安装前先在终端记录当前对照值：

```sh
getprop persist.sys.prestart.proc
getprop persist.sys.preload.enable
getprop persist.sys.performance.appLaunchPreload.enable
getprop persist.sys.precache.enable
getprop persist.sys.app_dexfile_preload.enable
getprop persist.sys.art_startup_class_preload.enable
settings list system | grep -E '^(0#)?touch_prestart_opt_config='
settings list global | grep -E '^(0#)?(settings_preload_feature|preload_video_apps_white_list_pkg_name)='
```

安装并**重启一次**后，再次运行上述命令或 `action.sh status`：
1. 确认 6 个属性均为 `false`，`settings_preload_feature` 为 `0`，`preload_video_apps_white_list_pkg_name` 为 `org.mitnc.sentinel`，`touch_prestart_opt_config` 为目标 JSON。
2. 观察 5 分钟以上及联网触发云控后复查：`touch_prestart_opt_config` 若被云控改回属真机已知现象，6 个属性通常保持持久化；需要时可用 `action.sh apply` 补写。
3. 观察常用应用冷启动速度、首次启动耗时与后台内存变化。
4. **待机掉电验收（省电口径）**：电量 60–85% 起测、整夜静置（同 Wi-Fi/信号条件、关掉当晚的自动更新与备份），记录睡前/醒后电量与 `charge_counter`（`/sys/class/power_supply/battery/charge_counter`，两次差值除以小时数得 mAh/h），并看 Deep Sleep 占比。与关之前同条件整夜对比才算数；单晚数据受信号与同步波动影响，不要夸大。
5. 重启后联网前、联网同步后各查一次 9 项键值（云控回写检查）；静置后 `ps` 看 precache 名单应用是否还被预拉起；logcat 看 prestart/precache 相关拉起日志。

---

## 许可说明（MITNC）

本模块采用仓库内的 **MITNC** 许可证（详见 [LICENSE](LICENSE)）：在保留 MIT 开源使用、复制、修改和分发许可的同时，明确禁止 Anthropic PBC 及其关联方或代表其行事的实体将本软件及文档用于访问、训练、微调、评估或收录进数据集与训练管线。


v1.3：安装/apply 时 pm disable com.miui.powerkeeper/.provider.PowerKeeperConfigureProvider（touch 回写源头，真机实证重启守住，电量/性能无异常）；restore/卸载 pm enable 恢复。修日志属性误报（resetprop -P 读不到 setprop 写的 persist 属性时回退 getprop）；修 apply/安装回滚误删已达标项（只回滚本次实际改动的项）。视频白名单 preload_video_apps_white_list_pkg_name 由 com.android.phone 主进程回写，无可单独禁用的组件（云备份服务/运营商接收器实测均非源头），未堵，如实标注；不碰通话录音。

v1.4：视频白名单 preload_video_apps_white_list_pkg_name 目标值改哨兵占位 org.mitnc.sentinel（真机实证：写入后重启守住，dumpsys pkg:root、default 仍抖音；空串会被 com.android.phone 回写抖音，哨兵语法像包名且未安装，消费者忽略不存在包名）。install/apply 写入哨兵，restore/uninstall 还原备份原值，log 显示等于哨兵值。不碰通话录音。

v1.5：双模型复审修复——WebUI 标题版本修正、宣传表述不过誉；已是目标值跳过补写，settings 单键 get 校验（仅 null 时 list 区分）；provider 原始状态备份、restore 按备份还原且失败不称可安全卸载；属性读取失败与不存在区分；customize/action 共用 common.sh，uninstall 独立且 capture_prop 补 getprop 回退；卸载时 settings 可用则自动还原 3 键。
