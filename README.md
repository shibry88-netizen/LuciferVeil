# LuciferVeil v2.0.1 — 环境隐藏套件（属性/残留 + 零宽防护）

> v2.0.1 变更：
> - **修复密钥模块误报「未安装」**：原来只检查 `/data/adb/tricky_store`，而 OhMyKeymint 的配置在 `/data/misc/keystore/omk`，现已识别三种后端（OhMyKeymint / TrickyStore / TEESimulator-RS）。
> - `status --json` 新增 `keymod_name`；`targets_ok` 同时支持 TrickyStore 的 `target.txt` 与 OMK 的 `injector.toml` `scoop` 数组。
> - `keypatch` 检测到 OMK 时不再写 `security_patch.txt`，改为指出 `config.toml` 里的补丁级别字段。
>
> v2.0.0 变更：
> - **合并 FuseFixer（零宽防护）**：WebUI 内一键检测 / 下载安装 FuseFixer，统一管理两套功能。
> - **全新 iOS 风格 WebUI**：大标题、inset grouped 列表、活动圆环健康度、iOS 开关与分段控件，浅色/深色自适应。
> - 新增 `luciferveil fusefixer status|install|uninstall` 子命令；`status --json` 增加 `fusefixer` 字段。
> - v1.1.0：修复 WebUI 命令接口类型错误（`Java exception was raised during method invocation`）。

KernelSU / Magisk / APatch 通用模块。依据三份材料收敛而成：

- Maple Detector 解决方案（2.6.0）
- 春秋检测器解决方案（146 条 + 修复脚本）
- Duck Detector 报告 `2510DRK44C`（2026-11-29）

> 仅供 Android 技术学习与环境自查；**禁止**用于绕过应用反作弊、风控或游戏作弊。属性/密钥操作可能不可逆，请先备份。

---

## 1. 它解决什么

Duck 报告里 **Bootloader / TEE 两张 DANGER 卡是同一个根因**：

```
Attested verifiedBootHash was present, but ro.boot.vbmeta.digest was empty.
```

LuciferVeil 做的事（最小干预，只修确实坏的）：

| 层 | 动作 | 对应检测 |
|---|---|---|
| vbmeta.digest | `resetprop -n ro.boot.vbmeta.digest <Attested verifiedBootHash>` | Duck Bootloader/TEE Mismatch；春秋 Boot Hash 不匹配 |
| 启动属性 | 只在值为 `0/orange/unlocked/permissive/userdebug/test-keys` 等**明确不安全值**时修正；空值/已正确一律不碰 | Maple 启动状态异常 / Bootloader；春秋解锁属性 |
| logd 残留 | 删除 `persist.logd.size*` | 春秋 Found property |
| vold 隔离残留 | 删除 `persist.sys.vold_app_data_isolation_enabled` | 春秋 Vold 隔离已开启 |
| /data/local/tmp | `chown shell:shell` + `chmod 771` | 春秋 Suspicious Surroundings (c) / 元数据异常族 |
| 高危残留 | 预览 + 确认后删除两份文档列出的 ~40 条路径 | 两份文档的「异常文件」族 |
| 密钥模块补丁 | 移植春秋 `Tampered Attestation Key(26)Pass.sh` | 春秋 26/31 标签 |

**它不做的**（脚本层做不到，见 §5）：挂载命名空间、SELinux 侧信道、Zygisk 痕迹、KSU/APatch 侧信道、系统库代码段脏页。

---

## 2. 安装

```
1. 管理器 → 模块 → 从本地安装 → 选择 LuciferVeil-v2.0.0.zip
2. 安装日志会显示 resetprop 是否可用，并立即应用一次
3. 重启（service.sh 开机自动应用）
4. 打开 WebUI（模块卡片上的 WebUI 按钮）或终端：
   sh /data/adb/modules/LuciferVeil/bin/luciferveil doctor
```

配置持久化在 `/data/adb/veil/config.sh`，模块升级不丢；卸载时一并删除。

---

## 3. CLI

```
luciferveil status [--json]    属性 / digest / 残留 / 脏页 一览
luciferveil apply              立即应用
luciferveil doctor             逐项体检，给出修复命令
luciferveil set-digest <hex>   写入 Attested verifiedBootHash 并应用
luciferveil config get|set KEY VALUE
luciferveil clean [--yes]      预览 / 删除高危残留路径
luciferveil keypatch [1|2]     写 security_patch.txt（1=标准，2=vendor=prop）
luciferveil fusefixer status   查看 FuseFixer / LSPosed 状态
luciferveil fusefixer install  下载并安装 FuseFixer（从官方 Release）
luciferveil fusefixer uninstall
luciferveil log
```

### digest 来源优先级

1. `VEIL_VBMETA_DIGEST` 显式 hex（`config set` 或 WebUI 输入）
2. `/data/adb/veil/vbmeta_digest`（`set-digest` 写入）
3. `/proc/bootconfig` / `/proc/cmdline` 里的 `androidboot.vbmeta.digest`（真实值，等于还原真相）
4. 都没有 → 保持不动并提示

> 不要凭空编一个 hash：它必须等于密钥模块在证明里上报的 `verifiedBootHash`。从 Duck 报告 `[Attestation] Attested boot hash:` 复制。

---

## 4. 配置项（`/data/adb/veil/config.sh`）

| 键 | 默认 | 说明 |
|---|---|---|
| `VEIL_MODE` | `minimal` | `minimal` 只修空值/不安全值；`aggressive` 强制对齐并创建缺失属性 |
| `VEIL_VBMETA_DIGEST` | `auto` | `auto` / 64hex / `off` |
| `VEIL_CLEAN_LOGD` | `1` | 删 persist.logd.size* |
| `VEIL_CLEAN_VOLD` | `1` | 删 vold 隔离属性（春秋提示与 Misc(3) 互斥，按需关） |
| `VEIL_FIX_TMP` | `1` | /data/local/tmp 属主权限 |
| `VEIL_CLEAN_DEX2OAT` | `0` | 删 `dalvik.vm.dex2oat-flags`（LSP 会改；可能影响 ART 行为） |
| `VEIL_CLEAN_PIF` | `0` | 删 pihooks/pixelprops/spoof.gms（在用 PIF 的别开） |
| `VEIL_USB_NONE` | `0` | `persist.sys.usb.config=none`（会关 MTP） |
| `VEIL_ADB_OFF` | `0` | 开机 `adb_enabled=0` |
| `VEIL_TARGETS` | maple, duck | doctor 检查 target.txt / 扫脏页用的包名 |

---

## 5. 必须手动做的事（模块管不了）

| 项 | 操作 | 来源 |
|---|---|---|
| SELinux 侧信道 | KernelSU 更新管理器 + 重新修补，开「隐藏 SELinux 修改」 | Maple 序章 / 春秋 §六 |
| 挂载 | 管理器开「默认卸载模块」；Zygisk-Next 排除策略「仅还原挂载」或换元模块（Hybrid-Mount） | Maple §三 |
| Zygisk 痕迹 | Zygisk-Next 开「使用 Zygisk 连接器」+「使用匿名内存」 | Maple 序章 |
| 零宽隐藏应用列表 | **Maple / Duck 不要加进 HMA 生效列表**；HMA 黑名单只勾 Root 管理器/模块类 | Maple「模块正确配置」 |
| 系统库脏页 | `libc/libandroid_runtime/libselinux` 被改写 = 有 Zygisk 模块 inline hook；停用 `hma_oss_zygisk` / `zygisk_lsposed` 逐个验证 | Duck Memory / Maple SMAPS |
| 密钥模块 | TrickyStore 写 `target.txt`（`com.maple.detect!`、`com.eltavine.duckdetector!`）；OhMyKeymint 写 `/data/misc/keystore/omk/injector.toml` 的 `scoop` 数组；security_patch.txt 要么正确要么删掉 | 两份文档 + OMK 配置指南 |
| keybox 厂商 | Duck `RKP map[3]=nubia` vs Xiaomi：keybox 来源厂商≠机型，换同厂商 keybox | Duck 报告 |
| /data/local/tmp inode > 10000 | Inode-Hijacker 脚本或恢复出厂 | 春秋 |
| KSU/APatch 侧信道 | 更新管理器重新修补；APatch 加 NoHello.kpm | 春秋 §九 |

---

## 6. 文件结构

```
LuciferVeil/
├── module.prop
├── customize.sh          安装：环境探测 + 落盘配置 + 立即应用
├── service.sh            开机晚期：等 boot_completed 后 apply_all
├── uninstall.sh          清理 /data/adb/veil
├── veil.sh               核心库（属性表 / digest / 清理 / 状态 / doctor / 密钥后端探测）
├── config.default.sh
├── bin/luciferveil       CLI
├── webroot/index.html    KernelSU/APatch WebUI
├── META-INF/...          Magisk 安装器 stub
├── scripts/build.sh      打包脚本（排除开发目录，直接产出可刷入 zip）
└── tools/                独立诊断脚本，不参与安装，见 tools/README.md
```

### 从源码构建

```sh
sh scripts/build.sh          # 产出 ../LuciferVeil-v<version>.zip 并打印路径与 SHA-256
```

不需要编译：整个模块是 POSIX sh + 单页 HTML，改完 `veil.sh` / `webroot/index.html` 直接重新打包即可。
安装后改 `veil.sh` 无需重刷，`/data/adb/modules/LuciferVeil/veil.sh` 即运行副本，改完重启手机或 `luciferveil apply` 生效。

---

## 7. 排错

- 安装日志显示「未找到 resetprop」：KernelSU 系把 `resetprop` 放到 `/data/adb/ksu/bin/`，或放到 `/data/adb/veil/bin/`；Magisk 系通常自带。
- 改了 digest 仍 Mismatch：确认复制的是 **Attested** boot hash（证书里的），不是 `ro.boot.vbmeta.hash_alg`；换 keybox 后 hash 会变，需重写。
- 属性改完又回去：有别的模块（PIF / 改机 / 一键隐藏）在同一时段写属性；`getprop | grep -i pihooks|pixelprops`，停掉后重启。
- `clean --yes` 删错东西：预览模式会先列路径，确认不是你自己的工具再删。

---

## 8. 许可与声明

代码部分 MIT。文档与方案来源：FengQiuFQ/Maple_Detector_Problem_Solution、mingzun09/Chunqiu-Detector-Problem-solution（CC BY-SA 4.0，本模块对其方案的引用与改编按同许可）。月虹模块仅参考了目录结构，未使用其二进制。
