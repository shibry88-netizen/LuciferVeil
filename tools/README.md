# tools/ — 独立诊断脚本

这些脚本**不参与模块安装**，只是把开发过程中写的一次性探针留在仓库里，方便复查检测项来源。
全部只读或需显式 `-y` / `--yes` 才会写入，可在手机上用 `su -c sh tools/xxx.sh` 直接跑。

| 文件 | 作用 | 是否写入 |
|---|---|---|
| `maple_probe.sh` | 只读探测：17 种零宽字符目录、`/data/local/tmp` 元数据、三个检测器进程的 SMAPS 脏页、可疑属性 | 否 |
| `duck_fix.sh` | 补齐 `ro.boot.vbmeta.digest`，含备份、回读校验、开机持久化 | 是（`-n` 为演练） |
| `duck_props_fix.sh` | 把被模块改错的 `ro.product.device/model/name` 对齐回真机值，并扫描改动源头 | 是（`-n` 为演练） |

模块本体（`veil.sh` / `bin/luciferveil`）已经覆盖了这三件事的常用路径，tools 仅作对照与排错用。
