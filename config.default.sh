# LuciferVeil 默认配置（复制到 /data/adb/veil/config.sh 后可改）
# 所有键必须以 VEIL_ 开头才会被读取
VEIL_MODE="minimal"             # minimal | aggressive
VEIL_VBMETA_DIGEST="auto"       # auto | <64hex> | off
VEIL_CLEAN_LOGD="1"
VEIL_CLEAN_VOLD="1"
VEIL_FIX_TMP="1"
VEIL_CLEAN_DEX2OAT="0"
VEIL_CLEAN_PIF="0"
VEIL_USB_NONE="0"
VEIL_ADB_OFF="0"
VEIL_TARGETS="com.maple.detect com.eltavine.duckdetector"
