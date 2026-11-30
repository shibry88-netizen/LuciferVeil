#!/system/bin/sh
# KernelSU / Magisk / APatch 开机晚期执行（等价于 /data/adb/service.d/）
MODDIR="${0%/*}"
VEIL_MODDIR="$MODDIR"
. "$MODDIR/veil.sh"

# 等系统启动完成再写属性，避免与其他模块抢写
_i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ $_i -lt 90 ]; do
    sleep 2
    _i=$((_i+1))
done

apply_all
