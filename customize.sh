#!/system/bin/sh
# =====================================================================
#  LuciferVeil 安装脚本（KernelSU / Magisk / APatch 通用）
#  MODPATH 由安装器注入；KSU 环境下 KSU=true
# =====================================================================
MODDIR="${MODPATH:-${0%/*}}"
VEIL_MODDIR="$MODDIR"
. "$MODDIR/veil.sh"

ui_print "- LuciferVeil $VEIL_VERSION  (环境隐藏 · 属性层 + 残留层)"
ui_print "- "
if [ "$KSU" = true ]; then
    ui_print "- 环境: KernelSU"
elif [ -d /data/adb/magisk ]; then
    ui_print "- 环境: Magisk"
elif [ -d /data/adb/ap ]; then
    ui_print "- 环境: APatch"
else
    ui_print "- 环境: 未识别（按通用路径安装）"
fi

chmod 755 "$MODDIR/bin/luciferveil" "$MODDIR/service.sh" "$MODDIR/uninstall.sh" 2>/dev/null
mkdir -p /data/adb/veil
chmod 700 /data/adb/veil
[ -f /data/adb/veil/config.sh ] || cp "$MODDIR/config.default.sh" /data/adb/veil/config.sh
chmod 600 /data/adb/veil/config.sh 2>/dev/null

ui_print "- "
if find_resetprop; then
    ui_print "- resetprop: $VEIL_RESETPROP"
else
    ui_print "! 未找到 resetprop：ro.* 属性无法改写（Duck 的 vbmeta.digest 修复依赖它）"
    ui_print "!  安装 KernelSU-Next / Magisk 的 resetprop，或把静态 resetprop 放到 /data/adb/veil/bin/"
fi

ui_print "- 立即应用一次（重启后由 service.sh 接管）"
apply_all | while IFS= read -r _l; do ui_print "  $_l"; done

ui_print "- "
ui_print "- 下一步：打开 WebUI 或终端执行  sh $MODDIR/bin/luciferveil doctor"
ui_print "- Duck 报告里的 Attested verifiedBootHash 需写入："
ui_print "-   sh $MODDIR/bin/luciferveil set-digest <64位hex>"
ui_print "- 仅供技术学习与环境自查，请勿用于绕过反作弊或风控。"
