#!/system/bin/sh
# 模块卸载时执行
rm -rf /data/adb/veil
# 属性是内存态（resetprop -n），重启后自动恢复；无需额外还原
echo "LuciferVeil 已移除（配置目录 /data/adb/veil 一并清理）。属性伪装将在重启后消失。"
