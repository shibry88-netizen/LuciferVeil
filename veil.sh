#!/system/bin/sh
# =====================================================================
#  LuciferVeil  —  core library (POSIX sh / mksh / toybox)
#  被 service.sh、customize.sh、bin/luciferveil 共同 source
#
#  设计原则：最小干预。只修正「空值」或「明确不安全值」的属性，
#  已经正确的属性一律不碰（aggressive 模式除外）。
# =====================================================================

VEIL_VERSION="2.0.1"
VEIL_ID="LuciferVeil"
VEIL_DATA="${VEIL_DATA:-/data/adb/veil}"
VEIL_LOG="$VEIL_DATA/veil.log"
VEIL_MODDIR="${VEIL_MODDIR:-/data/adb/modules/$VEIL_ID}"
VEIL_RESETPROP=""
VEIL_HAVE_RP="unknown"

vlog() {
    mkdir -p "$VEIL_DATA" 2>/dev/null
    _l="$(date '+%F %T') $*"
    echo "$_l" >> "$VEIL_LOG" 2>/dev/null
    echo "$_l"
}

# ------------------------------------------------------------------
# 配置
# ------------------------------------------------------------------
load_config() {
    VEIL_MODE="minimal"             # minimal | aggressive
    VEIL_VBMETA_DIGEST="auto"       # auto | <64hex> | off
    VEIL_CLEAN_LOGD="1"             # 清 persist.logd.size*（春秋 Found property）
    VEIL_CLEAN_VOLD="1"             # 删 persist.sys.vold_app_data_isolation_enabled
    VEIL_FIX_TMP="1"                # /data/local/tmp 属主/权限
    VEIL_CLEAN_DEX2OAT="0"          # 删 dalvik.vm.dex2oat-flags（LSP 常改）
    VEIL_CLEAN_PIF="0"              # 删 persist.sys.pihooks/pixelprops/spoof.gms
    VEIL_USB_NONE="0"               # persist.sys.usb.config=none（会关掉 MTP，默认关）
    VEIL_ADB_OFF="0"                # 开机关 adb（settings put global adb_enabled 0）
    VEIL_TARGETS="com.maple.detect com.eltavine.duckdetector"
    # 用户覆盖：只接受 VEIL_ 前缀
    if [ -f "$VEIL_DATA/config.sh" ]; then
        while IFS= read -r _line; do
            case "$_line" in
                VEIL_*=*) eval "$_line" ;;
            esac
        done < "$VEIL_DATA/config.sh"
    fi
    case "$VEIL_MODE" in minimal|aggressive) ;; *) VEIL_MODE="minimal" ;; esac
}

config_set() {
    [ $# -eq 2 ] || return 1
    case "$1" in VEIL_*) ;; *) return 1 ;; esac
    mkdir -p "$VEIL_DATA" 2>/dev/null || return 1
    _tmp="$VEIL_DATA/config.sh.tmp"
    {
        grep -v "^$1=" "$VEIL_DATA/config.sh" 2>/dev/null
        printf '%s="%s"\n' "$1" "$2"
    } > "$_tmp" && mv "$_tmp" "$VEIL_DATA/config.sh"
    chmod 600 "$VEIL_DATA/config.sh" 2>/dev/null
}

config_get() {
    case "$1" in VEIL_*) eval "printf '%s\\n' \"\$$1\"" ;; *) return 1 ;; esac
}

# ------------------------------------------------------------------
# resetprop 定位（KernelSU / Magisk / APatch 三系）
# ------------------------------------------------------------------
find_resetprop() {
    [ "$VEIL_HAVE_RP" = yes ] && return 0
    [ "$VEIL_HAVE_RP" = no ] && return 1
    for _c in ${RESETPROP:-} /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop \
              /data/adb/ap/bin/resetprop "$(command -v resetprop 2>/dev/null)"; do
        [ -n "$_c" ] && [ -x "$_c" ] || continue
        if "$_c" ro.build.type >/dev/null 2>&1; then
            VEIL_RESETPROP="$_c"; VEIL_HAVE_RP=yes; return 0
        fi
    done
    for _b in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox \
              "$(command -v busybox 2>/dev/null)"; do
        [ -n "$_b" ] && [ -x "$_b" ] || continue
        if "$_b" resetprop ro.build.type >/dev/null 2>&1; then
            VEIL_RESETPROP="$_b resetprop"; VEIL_HAVE_RP=yes; return 0
        fi
    done
    if command -v ksud >/dev/null 2>&1 && ksud resetprop ro.build.type >/dev/null 2>&1; then
        VEIL_RESETPROP="ksud resetprop"; VEIL_HAVE_RP=yes; return 0
    fi
    VEIL_HAVE_RP=no
    return 1
}

rp_get() {
    if find_resetprop; then $VEIL_RESETPROP "$1" 2>/dev/null
    else getprop "$1" 2>/dev/null; fi
}
rp_set() {
    find_resetprop || return 1
    $VEIL_RESETPROP -n "$1" "$2" >/dev/null 2>&1
}
rp_del() {
    find_resetprop || { setprop "$1" "" >/dev/null 2>&1; return $?; }
    $VEIL_RESETPROP -p --delete "$1" >/dev/null 2>&1 || setprop "$1" "" >/dev/null 2>&1
}

# ------------------------------------------------------------------
# 属性表： 名称;期望值;明确不安全的值(正则)
# ------------------------------------------------------------------
VEIL_PROPS="
ro.boot.flash.locked;1;0
ro.boot.verifiedbootstate;green;orange|red|yellow
ro.boot.vbmeta.device_state;locked;unlocked|orange
vendor.boot.vbmeta.device_state;locked;unlocked|orange
vendor.boot.verifiedbootstate;green;orange|red|yellow
ro.boot.veritymode;enforcing;disabled|logging
ro.boot.selinux;enforcing;permissive
ro.boot.warranty_bit;0;1
ro.warranty_bit;0;1
ro.vendor.boot.warranty_bit;0;1
ro.vendor.warranty_bit;0;1
sys.oem_unlock_allowed;0;1
ro.secureboot.lockstate;locked;unlocked
ro.debuggable;0;1
ro.force.debuggable;0;1
ro.secure;1;0
ro.adb.secure;1;0
ro.build.type;user;userdebug|eng
ro.build.tags;release-keys;test-keys|dev-keys
ro.crypto.state;encrypted;unencrypted
service.adb.root;0;1
"

# 仅 aggressive 模式启用（多为 OEM 专属属性，空值时不去创建）
VEIL_PROPS_AGG="
ro.oem_unlock_supported;0;1
ro.boot.realmebootstate;green;orange|red
ro.boot.realme.lockstate;1;0
partition.system.verified;0;1
partition.vendor.verified;0;1
partition.product.verified;0;1
partition.system_ext.verified;0;1
partition.odm.verified;0;1
"

# bootmode 含 recovery 的三组（aggressive 时置 unknown）
VEIL_BOOTMODE_PROPS="ro.bootmode ro.boot.bootmode vendor.boot.bootmode"

prop_state() {
    # $1 name  $2 expect  $3 bad_regex   -> stdout: ok|empty|bad|other
    _cur="$(rp_get "$1")"
    if [ -z "$_cur" ]; then echo empty
    elif [ "$_cur" = "$2" ]; then echo ok
    elif echo "$_cur" | grep -Eq "^($3)$"; then echo bad
    else echo other
    fi
}

fix_prop() {
    _name="$1"; _exp="$2"; _bad="$3"
    _cur="$(rp_get "$_name")"
    [ "$_cur" = "$_exp" ] && return 0
    _st="$(prop_state "$_name" "$_exp" "$_bad")"
    case "$_st" in
        bad)     rp_set "$_name" "$_exp" && vlog "prop  修正 $_name: '$_cur' -> '$_exp'" ;;
        empty)   [ "$VEIL_MODE" = aggressive ] && rp_set "$_name" "$_exp" && vlog "prop  创建 $_name=$_exp" ;;
        other)   [ "$VEIL_MODE" = aggressive ] && rp_set "$_name" "$_exp" && vlog "prop  强制 $_name: '$_cur' -> '$_exp'" ;;
    esac
    return 0
}

apply_props() {
    find_resetprop || { vlog "WARN  未找到 resetprop，ro.* 属性无法写入（其余修复继续）"; return 1; }
    echo "$VEIL_PROPS" | while IFS=';' read -r _n _e _b; do
        [ -n "$_n" ] && fix_prop "$_n" "$_e" "$_b"
    done
    if [ "$VEIL_MODE" = aggressive ]; then
        echo "$VEIL_PROPS_AGG" | while IFS=';' read -r _n _e _b; do
            [ -n "$_n" ] && fix_prop "$_n" "$_e" "$_b"
        done
        for _p in $VEIL_BOOTMODE_PROPS; do
            case "$(rp_get "$_p")" in
                *recovery*) rp_set "$_p" unknown && vlog "prop  bootmode '$_p' recovery -> unknown" ;;
            esac
        done
    fi
    return 0
}

# ------------------------------------------------------------------
# vbmeta.digest（Duck：Attested verifiedBootHash 有值但属性为空 → 两张卡判 Mismatch）
# ------------------------------------------------------------------
digest_source() {
    # 优先级：config 显式值 > /data/adb/veil/vbmeta_digest > bootconfig/cmdline 真实值
    if [ -n "$VEIL_VBMETA_DIGEST" ] && [ "$VEIL_VBMETA_DIGEST" != auto ] && [ "$VEIL_VBMETA_DIGEST" != off ]; then
        echo "config"; return
    fi
    if [ -s "$VEIL_DATA/vbmeta_digest" ]; then echo "file"; return; fi
    for _f in /proc/bootconfig /proc/cmdline; do
        [ -r "$_f" ] || continue
        _v="$(grep -oE 'androidboot\.vbmeta\.digest[ ="]*[0-9a-fA-F]{64}' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9a-fA-F]{64}')"
        [ -n "$_v" ] && { echo "boot"; return; }
    done
    echo "none"
}

digest_value() {
    case "$(digest_source)" in
        config) echo "$VEIL_VBMETA_DIGEST" ;;
        file)   cat "$VEIL_DATA/vbmeta_digest" ;;
        boot)
            for _f in /proc/bootconfig /proc/cmdline; do
                [ -r "$_f" ] || continue
                _v="$(grep -oE 'androidboot\.vbmeta\.digest[ ="]*[0-9a-fA-F]{64}' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9a-fA-F]{64}')"
                [ -n "$_v" ] && { echo "$_v"; return; }
            done ;;
    esac
}

apply_digest() {
    [ "$VEIL_VBMETA_DIGEST" = off ] && return 0
    _want="$(digest_value)"
    if [ -z "$_want" ]; then
        vlog "WARN  vbmeta.digest 无可用来源：请用 luciferveil set-digest <Attested verifiedBootHash> 指定"
        return 1
    fi
    _cur="$(rp_get ro.boot.vbmeta.digest)"
    if [ "$_cur" != "$_want" ]; then
        rp_set ro.boot.vbmeta.digest "$_want" && vlog "prop  ro.boot.vbmeta.digest: '${_cur:-<empty>}' -> '$_want' [$(digest_source)]"
    fi
    return 0
}

# ------------------------------------------------------------------
# 残留清理
# ------------------------------------------------------------------
clean_logd() {
    [ "$VEIL_CLEAN_LOGD" = 1 ] || return 0
    for _p in persist.logd.size persist.logd.size.crash persist.logd.size.system persist.logd.size.main; do
        _v="$(getprop "$_p" 2>/dev/null)"
        [ -n "$_v" ] || continue
        rp_del "$_p" && vlog "clean persist.logd 残留: $_p='$_v' 已删除"
    done
}

clean_vold() {
    [ "$VEIL_CLEAN_VOLD" = 1 ] || return 0
    _v="$(getprop persist.sys.vold_app_data_isolation_enabled 2>/dev/null)"
    [ -n "$_v" ] || return 0
    rp_del persist.sys.vold_app_data_isolation_enabled && vlog "clean vold 隔离残留: persist.sys.vold_app_data_isolation_enabled='$_v' 已删除"
}

clean_dex2oat() {
    [ "$VEIL_CLEAN_DEX2OAT" = 1 ] || return 0
    _v="$(getprop dalvik.vm.dex2oat-flags 2>/dev/null)"
    [ -n "$_v" ] || return 0
    rp_del dalvik.vm.dex2oat-flags && vlog "clean dex2oat 残留: dalvik.vm.dex2oat-flags='$_v' 已删除"
}

clean_pif() {
    [ "$VEIL_CLEAN_PIF" = 1 ] || return 0
    getprop 2>/dev/null | grep -oE '\[(persist\.sys\.(pihooks|pixelprops)[^]]*|persist\.sys\.spoof\.gms)\]' \
        | tr -d '[]' | while read -r _p; do
        [ -n "$_p" ] && rp_del "$_p" && vlog "clean PIF 残留: $_p 已删除"
    done
}

fix_tmp() {
    [ "$VEIL_FIX_TMP" = 1 ] || return 0
    [ -d /data/local/tmp ] || return 0
    chown shell:shell /data/local/tmp 2>/dev/null
    chmod 771 /data/local/tmp 2>/dev/null
}

usb_none() {
    [ "$VEIL_USB_NONE" = 1 ] || return 0
    rp_set persist.sys.usb.config none && vlog "prop  persist.sys.usb.config -> none"
}

adb_off() {
    [ "$VEIL_ADB_OFF" = 1 ] || return 0
    settings put global adb_enabled 0 2>/dev/null && vlog "adb_enabled -> 0"
}

apply_all() {
    load_config
    vlog "==== apply (mode=$VEIL_MODE) ===="
    apply_props
    apply_digest
    clean_logd
    clean_vold
    clean_dex2oat
    clean_pif
    fix_tmp
    usb_none
    adb_off
    vlog "==== apply done ===="
}

# ------------------------------------------------------------------
# 高危残留路径（两份文档合并，去重；不含 /system 系统文件）
# ------------------------------------------------------------------
VEIL_RESIDUE="
/data/local/stryker /data/system/AppRetention /data/system/appretention
/data/local/tmp/luckys /data/local/tmp/input_devices /data/local/tmp/HyperCeiler
/data/local/tmp/hyperceiler /data/local/tmp/simpleHook /data/local/tmp/simplehook
/data/local/tmp/DisabledAllGoogleServices /data/local/tmp/disabledallgoogleservices
/data/local/MIO /data/local/mio /data/DNA /data/dna
/data/local/tmp/cleaner_starter /data/local/tmp/byyang /data/local/tmp/mount_mask
/data/local/tmp/mount_mark /data/local/tmp/scriptTMP /data/local/tmp/scripttmp /data/local/luckys
/data/local/tmp/horae_control.log /data/gpu_freq_table.conf
/storage/emulated/0/Download/advanced /storage/emulated/0/Documents/advanced
/data/system/NoActive /data/system/noactive /data/system/Freezer /data/system/freezer
/storage/emulated/0/Android/naki /data/swap_config.conf /data/local/tmp/resetprop
/dev/cpuset/AppOpt /data/encore/default_cpu_gov /data/encore/custom_default_cpu_gov
/system/bin/encore_profiler /data/local/tmp/encore_logo.png /data/local/tmp/yshell
/storage/emulated/0/MT2
"

residue_present() {
    for _p in $VEIL_RESIDUE; do [ -e "$_p" ] && echo "$_p"; done
}

clean_residue() {
    _list="$(residue_present)"
    [ -z "$_list" ] && { echo "无高危残留路径。"; return 0; }
    echo "$_list" | while read -r _p; do echo "  [存在] $_p"; done
    if [ "$1" = --yes ]; then
        echo "$_list" | while read -r _p; do rm -rf "$_p" 2>/dev/null && vlog "clean 已删除: $_p"; done
        echo "已删除上列路径。重启后复测。"
    else
        echo "（预览模式；确认无误后执行: luciferveil clean --yes）"
    fi
}

# ------------------------------------------------------------------
# 密钥模块 security_patch.txt（春秋 Tampered Attestation Key(26) 脚本移植）
# ------------------------------------------------------------------
keypatch() {
    _ts="$KEY_DIR_TS"
    if [ ! -d "$_ts" ]; then
        case "$(key_backend)" in
            *omk*)
                echo "当前密钥后端是 OhMyKeymint，不使用 security_patch.txt。"
                echo "请改 $KEY_DIR_OMK/config.toml 里的补丁级别字段（改完需重启 keymint）："
                grep -nE 'patch|security' "$KEY_DIR_OMK/config.toml" 2>/dev/null | head -8
                echo "本命令仅服务 TrickyStore / TEESimulator-RS。"
                ;;
            *) echo "未检测到密钥模块（OhMyKeymint / TrickyStore / TEESimulator-RS）" ;;
        esac
        return 1
    fi
    _mode="${1:-1}"
    _line="$(grep '^ro.build.version.security_patch=' /system/build.prop 2>/dev/null)"
    if [ -n "$_line" ]; then
        _full="${_line#*=}"; _ym="$(echo "$_full" | cut -d'-' -f1-2 | tr -d '-')"
    else
        _full="$(getprop ro.build.version.security_patch 2>/dev/null)"; _ym="$(echo "$_full" | cut -d'-' -f1-2 | tr -d '-')"
    fi
    [ -f "$_ts/security_patch.txt" ] && cp "$_ts/security_patch.txt" "$_ts/security_patch.txt.bak"
    if [ "$_mode" = 2 ]; then
        printf 'system=%s\nboot=%s\nvendor=prop\n' "$_ym" "$_full" > "$_ts/security_patch.txt"
    else
        printf 'system=%s\nboot=%s\nvendor=%s\n' "$_ym" "$_full" "$_full" > "$_ts/security_patch.txt"
    fi
    echo "已写入 $_ts/security_patch.txt (mode=$_mode):"; cat "$_ts/security_patch.txt"
}

# ------------------------------------------------------------------
# FuseFixer 集成（零宽目录读取防护）
#   本体是 LSPosed 模块（hook MediaProvider FuseDaemon），无法编译进 shell
#   模块。这里提供「检测 + 一键下载安装 + 状态」，由 WebUI 统一管理。
#   不内置 APK：FuseFixer 未声明开源许可证，仅从官方 Release 拉取安装。
# ------------------------------------------------------------------
FF_PKG="io.github.a13e300.fusefixer"
FF_APK="/data/local/tmp/FuseFixer.apk"
FF_FALLBACK_URL="https://github.com/5ec1cff/FuseFixer/releases/download/38/FuseFixer-38-3574975-1776151966656-release.apk"

ff_installed() {
    pm list packages 2>/dev/null | grep -q "^package:$FF_PKG$"
}

ff_lsposed() {
    [ -d /data/adb/modules/zygisk_lsposed ] && return 0
    [ -d /data/adb/lspd ] && return 0
    [ -d /data/adb/modules/lsposed ] && return 0
    return 1
}

ff_url() {
    _u="$(curl -sL --max-time 15 https://api.github.com/repos/5ec1cff/FuseFixer/releases/latest 2>/dev/null \
        | grep -o 'https://github.com/[^"]*\.apk' | head -1)"
    [ -n "$_u" ] && { echo "$_u"; return; }
    echo "$FF_FALLBACK_URL"
}

ff_install() {
    if ff_installed; then echo "FuseFixer 已安装 ($FF_PKG)，无需重复安装。"; return 0; fi
    _u="$(ff_url)"
    echo "下载: $_u"
    if command -v curl >/dev/null 2>&1; then
        curl -L --max-time 180 -o "$FF_APK" "$_u" || { echo "下载失败（网络？）"; return 1; }
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$FF_APK" "$_u" || { echo "下载失败（网络？）"; return 1; }
    else
        echo "无 curl/wget。请手动下载后执行: pm install -r <apk路径>"; return 1
    fi
    [ -s "$FF_APK" ] || { echo "下载的 APK 为空"; return 1; }
    echo "安装: $FF_APK"
    pm install -r "$FF_APK" 2>&1
    if ff_installed; then
        echo "✓ 已安装。请到 LSPosed 管理器：启用 FuseFixer，作用域勾选 com.android.providers.media，然后重启。"
        return 0
    fi
    echo "安装未成功。可手动执行: pm install -r $FF_APK"
    return 1
}

ff_uninstall() {
    ff_installed || { echo "FuseFixer 未安装。"; return 0; }
    pm uninstall "$FF_PKG" 2>&1
}

# ------------------------------------------------------------------
# 状态 / 诊断
# ------------------------------------------------------------------
tmp_meta() {
    [ -d /data/local/tmp ] || { echo "missing"; return; }
    stat -c '%U:%G %a %i' /data/local/tmp 2>/dev/null || echo "unknown"
}

module_dir_exists() { [ -d "/data/adb/modules/$1" ]; }

# ------------------------------------------------------------------
# 密钥后端探测
#   TrickyStore / TEESimulator-RS : /data/adb/tricky_store
#   OhMyKeymint (OMK)             : /data/misc/keystore/omk + /data/adb/modules/oh_my_keymint
# 两者目录结构、配置格式完全不同，不能只看一个路径。
# ------------------------------------------------------------------
KEY_DIR_TS="/data/adb/tricky_store"
KEY_DIR_OMK="/data/misc/keystore/omk"
OMK_MODDIR="/data/adb/modules/oh_my_keymint"

omk_installed() {
    [ -d "$KEY_DIR_OMK" ] || [ -f "$KEY_DIR_OMK/config.toml" ] || [ -d "$OMK_MODDIR" ]
}

key_backend() {
    _b=""
    [ -d "$KEY_DIR_TS" ] && _b="tricky_store"
    if omk_installed; then _b="${_b:+$_b+}omk"; fi
    echo "${_b:-none}"
}

key_backend_name() {
    case "$(key_backend)" in
        omk)          echo "OhMyKeymint" ;;
        tricky_store) echo "TrickyStore" ;;
        *+*)          echo "OhMyKeymint + TrickyStore" ;;
        *)            echo "未安装" ;;
    esac
}

keybox_any() {
    [ -f "$KEY_DIR_TS/keybox.xml" ] \
        || [ -f "$KEY_DIR_OMK/keybox.xml" ] \
        || [ -f "$KEY_DIR_OMK/keybox_strongbox.xml" ]
}

# 列出各后端已覆盖的包名（TS: target.txt 每行；OMK: injector.toml 的 scoop 数组）
key_targets() {
    _any=1
    if [ -f "$KEY_DIR_TS/target.txt" ]; then
        cat "$KEY_DIR_TS/target.txt"
        _any=0
    fi
    if [ -f "$KEY_DIR_OMK/injector.toml" ]; then
        awk '/^[[:space:]]*scoop[[:space:]]*=/{f=1} f{print} f&&/\]/{f=0}' "$KEY_DIR_OMK/injector.toml" \
            | tr ',' '\n' | sed -n 's/.*"\([^"]*\)".*/\1/p'
        _any=0
    fi
    [ "$_any" = 0 ]
}

# 检测器进程里 r-xp 系统库代码段的 Private_Dirty（Maple「SMAPS 页面异常」/ Duck「Memory」同源）
dirty_libs() {
    for _pkg in $VEIL_TARGETS; do
        _pids="$(pidof "$_pkg" 2>/dev/null)"
        [ -z "$_pids" ] && continue
        for _pid in $_pids; do
            [ -r "/proc/$_pid/smaps" ] || continue
            awk -v pkg="$_pkg" -v pid="$_pid" '
                /^[0-9a-f]+-[0-9a-f]+ / {
                    if (inseg && dirty > 0) printf "%s\t%s\t%s\t%d\n", pkg, pid, path, dirty
                    inseg = ($2 == "r-xp" && $0 ~ /\.so/)
                    if (inseg) { path = $6; dirty = 0 }
                    next
                }
                inseg && /^Private_Dirty:/ { dirty = $2 }
                END { if (inseg && dirty > 0) printf "%s\t%s\t%s\t%d\n", pkg, pid, path, dirty }
            ' "/proc/$_pid/smaps" 2>/dev/null
        done
    done
}

json_escape() { sed 's/\\/\\\\/g; s/"/\\"/g'; }

json_join() {
    _out=""
    while IFS= read -r _l; do
        [ -z "$_l" ] && continue
        [ -n "$_out" ] && _out="$_out,"
        _out="$_out$_l"
    done
    echo "$_out"
}

json_status() {
    load_config
    _tm="$(tmp_meta)"
    _owner="$(echo "$_tm" | cut -d' ' -f1)"
    _perm="$(echo "$_tm" | cut -d' ' -f2)"
    _inode="$(echo "$_tm" | cut -d' ' -f3)"
    _digest="$(rp_get ro.boot.vbmeta.digest)"
    _want="$(digest_value)"
    _src="$(digest_source)"

    _props=""
    {
        echo "$VEIL_PROPS"
        echo "$VEIL_PROPS_AGG"
    } | while IFS=';' read -r _n _e _b; do
        [ -z "$_n" ] && continue
        _cur="$(rp_get "$_n")"
        _st="$(prop_state "$_n" "$_e" "$_b")"
        printf '{"name":"%s","expect":"%s","actual":"%s","state":"%s"}\n' "$_n" "$_e" "$_cur" "$_st"
    done | json_join > "$VEIL_DATA/.props.json"

    _res="$(residue_present | sed 's/.*/"&"/' | json_join)"
    _dirty="$(dirty_libs | awk -F'\t' '{printf "{\"pkg\":\"%s\",\"pid\":%s,\"lib\":\"%s\",\"dirty\":%s}\n",$1,$2,$3,$4}' | json_join)"

    _rp=no; find_resetprop && _rp=yes
    _ksu=no; [ -d /data/adb/ksu ] && _ksu=yes
    _mag=no; [ -d /data/adb/magisk ] && _mag=yes
    _ap=no; [ -d /data/adb/ap ] && _ap=yes
    _keymod="$(key_backend)"
    _keyname="$(key_backend_name)"
    _keybox=no; keybox_any && _keybox=yes
    _sp=no; [ -f "$KEY_DIR_TS/security_patch.txt" ] && _sp=yes
    _tgt_ok=yes; _tgt_missing=""
    if [ "$_keymod" != "none" ]; then
        for _t in $VEIL_TARGETS; do
            key_targets | grep -q "^$_t" || _tgt_missing="$_tgt_missing $_t"
        done
        [ -n "$_tgt_missing" ] && _tgt_ok=no
    else
        _tgt_ok=na
    fi
    _hma=no; for _m in /data/adb/modules/*; do case "$(basename "$_m")" in hma*|*HMA*) _hma=yes ;; esac; done
    _zygisk=no; module_dir_exists zygisksu && _zygisk=yes
    _lsposed=no; module_dir_exists zygisk_lsposed && _lsposed=yes

    _ff_ins=no; ff_installed && _ff_ins=yes
    _ff_lsp=no; ff_lsposed && _ff_lsp=yes

    cat <<EOF
{"version":"$VEIL_VERSION","mode":"$VEIL_MODE","resetprop":"$_rp",
"manager":{"ksu":"$_ksu","magisk":"$_mag","apatch":"$_ap"},
"keymod":"$_keymod","keymod_name":"$_keyname","keybox":"$_keybox","security_patch":"$_sp","targets_ok":"$_tgt_ok","targets_missing":"${_tgt_missing# }",
"hma":"$_hma","zygisk":"$_zygisk","lsposed":"$_lsposed",
"fusefixer":{"installed":"$_ff_ins","lsposed":"$_ff_lsp","pkg":"$FF_PKG"},
"digest":{"actual":"$(echo "$_digest" | json_escape)","expected":"$(echo "$_want" | json_escape)","source":"$_src"},
"tmp":{"owner":"$_owner","perm":"$_perm","inode":"$_inode"},
"props":[$(cat "$VEIL_DATA/.props.json")],
"residue":[$_res],
"dirty":[$_dirty]}
EOF
    rm -f "$VEIL_DATA/.props.json"
}

human_status() {
    load_config
    echo "LuciferVeil $VEIL_VERSION   mode=$VEIL_MODE   resetprop=$(find_resetprop && echo "$VEIL_RESETPROP" || echo '未找到')"
    echo
    echo "[属性]"
    printf '  %-38s %-16s %s\n' "属性" "当前" "状态"
    {
        echo "$VEIL_PROPS"
        echo "$VEIL_PROPS_AGG"
    } | while IFS=';' read -r _n _e _b; do
        [ -z "$_n" ] && continue
        _cur="$(rp_get "$_n")"
        _st="$(prop_state "$_n" "$_e" "$_b")"
        case "$_st" in
            ok) _mark="✓" ;;
            empty) _mark="· 空(仅aggressive创建)" ;;
            bad) _mark="✗ 不安全 → $_e" ;;
            other) _mark="? 非期望值(仅aggressive改)" ;;
        esac
        printf '  %-38s %-16s %s\n' "$_n" "${_cur:-<empty>}" "$_mark"
    done
    echo
    echo "[vbmeta.digest]"
    echo "  当前     : $(rp_get ro.boot.vbmeta.digest)"
    echo "  期望($(digest_source)): $(digest_value)"
    echo
    echo "[/data/local/tmp] $(tmp_meta)   (期望 shell:shell 771, inode<10000)"
    echo
    echo "[残留路径]"; residue_present | sed 's/^/  [存在] /' || true
    echo
    echo "[检测器进程脏页]"; dirty_libs | awk -F'\t' '{printf "  %s pid=%s  %s  Private_Dirty=%s kB\n",$1,$2,$3,$4}'
    echo
    echo "[密钥模块] 后端=$(key_backend_name)  keybox=$(keybox_any && echo yes || echo no)  security_patch=$( [ -f "$KEY_DIR_TS/security_patch.txt" ] && echo yes || echo no )"
    echo "           TS=$KEY_DIR_TS  OMK=$KEY_DIR_OMK"
    for _t in $VEIL_TARGETS; do
        if key_targets 2>/dev/null | grep -q "^$_t"; then echo "  target ✓ $_t"; else echo "  target ✗ $_t 未在 target/scoop"; fi
    done
    echo
    echo "[其他模块] HMA=$(for _m in /data/adb/modules/*; do case "$(basename "$_m")" in hma*) printf '%s ' "$(basename "$_m")";; esac; done)  Zygisk=$(module_dir_exists zygisksu && echo zygisksu)  LSPosed=$(module_dir_exists zygisk_lsposed && echo zygisk_lsposed)"
}

doctor() {
    load_config
    _issues=0
    echo "=================== LuciferVeil doctor ==================="
    echo "内核   : $(uname -r)"
    echo "SELinux: $(getenforce 2>/dev/null)"
    echo
    if find_resetprop; then echo "✓ resetprop: $VEIL_RESETPROP"
    else echo "✗ 未找到 resetprop —— ro.* 属性无法改写。安装 KernelSU-Next/Magisk 的 resetprop，或把静态 resetprop 放到 /data/adb/veil/bin/"; _issues=$((_issues+1)); fi

    _kb="$(key_backend)"
    if [ "$_kb" != "none" ]; then
        echo "✓ 密钥后端: $(key_backend_name)"
        [ -d "$KEY_DIR_TS" ] && echo "  · TrickyStore 目录 $KEY_DIR_TS"
        omk_installed && echo "  · OhMyKeymint 目录 $KEY_DIR_OMK（模块 $OMK_MODDIR）"
        _miss=""
        for _t in $VEIL_TARGETS; do key_targets | grep -q "^$_t" || _miss="$_miss $_t"; done
        if [ -n "$_miss" ]; then
            echo "✗ 未被密钥模块覆盖:$_miss"
            [ -f "$KEY_DIR_TS/target.txt" ] && echo "  TS: echo 'com.eltavine.duckdetector!' >> $KEY_DIR_TS/target.txt"
            [ -f "$KEY_DIR_OMK/injector.toml" ] && echo "  OMK: 把包名加进 $KEY_DIR_OMK/injector.toml 的 scoop 数组"
            _issues=$((_issues+1))
        else echo "✓ 目标应用已全部覆盖"; fi
        keybox_any && echo "✓ keybox.xml 存在" || { echo "✗ keybox.xml 缺失"; _issues=$((_issues+1)); }
        if [ -f "$KEY_DIR_TS/security_patch.txt" ]; then
            echo "· security_patch.txt 存在（若报 26/31 标签可用 keypatch 重写）"
        elif [ -d "$KEY_DIR_TS" ]; then
            echo "· security_patch.txt 不存在（自动取值，正常）"
        fi
        [ -d "$KEY_DIR_TS" ] || echo "· 当前为 OMK 后端，补丁级别在 $KEY_DIR_OMK/config.toml，keypatch 不适用"
    else
        echo "✗ 未检测到密钥模块（OhMyKeymint / TrickyStore / TEESimulator-RS）—— TEE/证书项无法收敛"; _issues=$((_issues+1))
    fi

    _cur="$(rp_get ro.boot.vbmeta.digest)"; _want="$(digest_value)"
    if [ -z "$_want" ]; then echo "? vbmeta.digest 无期望值来源 —— 把 Duck 报告里的 Attested verifiedBootHash 用 set-digest 写入"; _issues=$((_issues+1))
    elif [ "$_cur" != "$_want" ]; then echo "✗ vbmeta.digest 不一致: '$_cur' != '$_want'  →  luciferveil apply"; _issues=$((_issues+1))
    else echo "✓ vbmeta.digest 与期望一致"; fi

    _tm="$(tmp_meta)"
    if [ "$_tm" = missing ]; then
        echo "· /data/local/tmp 不存在（春秋把缺失视为异常；mkdir 后 apply 可修复）"
    else
        _own="$(echo "$_tm" | cut -d' ' -f1)"; _perm="$(echo "$_tm" | cut -d' ' -f2)"; _ino="$(echo "$_tm" | cut -d' ' -f3)"
        [ "$_own" = shell:shell ] && echo "✓ /data/local/tmp 属主 shell:shell" || { echo "✗ /data/local/tmp 属主 $_own（apply 自动修）"; _issues=$((_issues+1)); }
        [ "$_perm" = 771 ] && echo "✓ /data/local/tmp 权限 771" || { echo "✗ /data/local/tmp 权限 $_perm（apply 自动修）"; _issues=$((_issues+1)); }
        if [ "${_ino:-0}" -gt 10000 ] 2>/dev/null; then echo "✗ /data/local/tmp inode=$_ino > 10000 —— 用 Inode-Hijacker 脚本或恢复出厂"; _issues=$((_issues+1)); else echo "✓ /data/local/tmp inode=$_ino"; fi
    fi

    _res="$(residue_present)"
    if [ -n "$_res" ]; then echo "✗ 高危残留路径存在:"; echo "$_res" | sed 's/^/     /'; echo "  →  luciferveil clean --yes"; _issues=$((_issues+1)); else echo "✓ 无高危残留路径"; fi

    _d="$(dirty_libs)"
    if [ -n "$_d" ]; then
        echo "✗ 检测器进程内系统库代码段被改写（inline hook 痕迹）:"; echo "$_d" | awk -F'\t' '{printf "     %s pid=%s %s Private_Dirty=%s kB\n",$1,$2,$3,$4}'
        echo "  →  逐个停用注入型 Zygisk 模块（hma_oss_zygisk / zygisk_lsposed）后重启复扫"; _issues=$((_issues+1))
    else echo "✓ 检测器未运行或未发现脏页（检测器需先打开）"; fi

    echo
    echo "· 提示：Maple/Duck 的 SELinux 侧信道、挂载命名空间、Zygisk 痕迹、KSU 侧信道属于内核/框架层，"
    echo "  本模块不处理——依赖管理器「隐藏 SELinux 修改」「默认卸载模块」、Zygisk-Next「匿名内存+连接器」、HMA 作用域。"
    echo "· Duck 的 RKP manufacturer 不匹配（keybox 来源厂商≠机型）属 keybox 来源问题，需换同厂商 keybox。"
    echo
    echo "问题数: $_issues"
    return 0
}

usage() {
    cat <<'EOF'
LuciferVeil — 环境隐藏（属性层 + 残留层）  用法:
  luciferveil status [--json]    查看属性/摘要/残留/脏页状态
  luciferveil apply              立即应用（service.sh 开机也会跑）
  luciferveil doctor             逐项体检并给出修复建议
  luciferveil set-digest <hex>   写入 Attested verifiedBootHash 并立即应用
  luciferveil config get|set <KEY> [VALUE]
  luciferveil clean [--yes]      预览/删除两份文档列出的高危残留路径
  luciferveil keypatch [1|2]     写入密钥模块 security_patch.txt
  luciferveil fusefixer status|install|uninstall   零宽防护（FuseFixer 检测/安装）
  luciferveil log                查看日志
EOF
}
