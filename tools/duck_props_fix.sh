#!/system/bin/sh
# ============================================================
#  duck_props_fix.sh  v1.0
#  修复 Duck 的 System Properties DANGER
#  根因：ro.product.device/model/name 被改成另一台机器
#        (warsaw / 2604FRK1EC)，但 Build.* 常量仍是真机
#        (annibale / 2510DRK44C)，三路交叉验证矛盾
#  做法：resetprop 把三个属性改回真机值，与 Build.* 对齐
# ============================================================

set -u

# 真机值（来自你这份 Duck 报告的 Build.* 常量）
REAL_DEVICE="annibale"
REAL_MODEL="2510DRK44C"
REAL_NAME="annibale"

DO_WRITE=1
RP=""

say(){  printf '%s\n' "$*"; }
ok(){   printf '  [ok] %s\n' "$*"; }
warn(){ printf '  [!!] %s\n' "$*"; }
info(){ printf '  [--] %s\n' "$*"; }
hr(){   printf '%s\n' "------------------------------------------------------------"; }

usage(){
  printf '%s\n' \
  "duck_props_fix.sh v1.0  -  对齐 ro.product.* 与 Build.*" \
  "" \
  "用法:" \
  "  sh duck_props_fix.sh        修复（默认）" \
  "  sh duck_props_fix.sh -n     只体检，不写入" \
  "  sh duck_props_fix.sh -h     帮助" \
  "" \
  "执行: su -c 'sh /sdcard/duck_props_fix.sh'"
}

# ---------- 参数 ----------
while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DO_WRITE=0 ;;
    -h|--help)    usage; exit 0 ;;
    -*)           warn "未知参数: $1"; usage; exit 2 ;;
  esac
  shift
done

hr
say " duck_props_fix.sh  |  System Properties DANGER 修复"
hr

# ---------- 环境 ----------
if [ "$(id -u 2>/dev/null)" != "0" ]; then
  warn "需要 root"; info "请用: su -c 'sh $0'"; exit 1
fi
command -v getprop >/dev/null 2>&1 || { warn "不是 Android 环境"; exit 1; }

for p in "$(command -v resetprop 2>/dev/null)" \
         /data/adb/ksu/bin/resetprop \
         /data/adb/magisk/resetprop \
         /data/adb/ap/bin/resetprop \
         /data/adb/apd/bin/resetprop \
         /debug_ramdisk/resetprop; do
  if [ -n "$p" ] && [ -x "$p" ]; then RP="$p"; break; fi
done
[ -n "$RP" ] && ok "resetprop: $RP" || { warn "找不到 resetprop"; DO_WRITE=0; }

# ---------- 1. 读真机值 ----------
hr
say "1) 确认真机身份（从 Build.* 常量推导）"
hr
FP=$(getprop ro.build.fingerprint)
say "  ro.build.fingerprint : $FP"
info "Build.* 常量来自 framework，resetprop 改不动 -> 以它为准"
say "  目标 device : $REAL_DEVICE"
say "  目标 model  : $REAL_MODEL"
say "  目标 name   : $REAL_NAME"

# ---------- 2. 体检 ----------
hr
say "2) 当前属性 vs 真机值"
hr
MISMATCH=0
check_prop(){
  _k="$1"; _want="$2"; _cur=$(getprop "$_k")
  if [ "$_cur" = "$_want" ]; then
    ok "$_k = $_cur   (已对齐)"
  else
    warn "$_k = ${_cur:-(空)}   应为 $_want   <-- 矛盾"
    MISMATCH=$((MISMATCH+1))
  fi
}
check_prop ro.product.device "$REAL_DEVICE"
check_prop ro.product.model  "$REAL_MODEL"
check_prop ro.product.name   "$REAL_NAME"

# 顺带观察（不修，仅提示）
SFP=$(getprop ro.system.build.fingerprint)
VFP=$(getprop ro.vendor.build.fingerprint)
[ -n "$SFP" ] && info "ro.system.build.fingerprint = $SFP"
[ -n "$VFP" ] && info "ro.vendor.build.fingerprint  = $VFP"
info "system/vendor 分区指纹与 Build.* 不同属正常（分区来源不同），Duck 未就此报 Critical"

# ---------- 3. 备份 ----------
TS=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo manual)
BK=""
for d in /sdcard /storage/emulated/0 /data/local/tmp .; do
  if [ -d "$d" ] && { : > "$d/.dk_chk" 2>/dev/null; }; then
    rm -f "$d/.dk_chk" 2>/dev/null
    BK="$d/duck_props_backup_$TS.txt"
    break
  fi
done
if [ -n "$BK" ]; then
  {
    printf '%s\n' "== duck_props_fix backup $TS =="
    printf 'ro.product.device=%s\n' "$(getprop ro.product.device)"
    printf 'ro.product.model=%s\n'  "$(getprop ro.product.model)"
    printf 'ro.product.name=%s\n'   "$(getprop ro.product.name)"
    printf 'ro.build.fingerprint=%s\n' "$(getprop ro.build.fingerprint)"
  } > "$BK" 2>/dev/null && ok "原值已备份: $BK"
fi

# ---------- 4. 写入 ----------
hr
say "3) 对齐属性"
hr
if [ "$DO_WRITE" = "0" ]; then
  info "dry-run，跳过写入"
else
  fix_prop(){
    _k="$1"; _v="$2"
    if $RP -n "$_k" "$_v" >/dev/null 2>&1; then
      _n=$(getprop "$_k")
      if [ "$_n" = "$_v" ]; then ok "$_k -> $_n"
      else warn "$_k 回读不一致: ${_n:-(空)}"; fi
    else
      warn "$_k 写入失败"
    fi
  }
  fix_prop ro.product.device "$REAL_DEVICE"
  fix_prop ro.product.model  "$REAL_MODEL"
  fix_prop ro.product.name   "$REAL_NAME"
fi

# ---------- 5. 找源头 ----------
hr
say "4) 排查是谁改的（重要：不改源头，重启会复发）"
hr
info "扫描 /data/adb/modules 下包含 ro.product 的脚本:"
FOUND=0
for d in /data/adb/modules/*; do
  [ -d "$d" ] || continue
  for s in post-fs-data.sh service.sh customize.sh uninstall.sh; do
    [ -f "$d/$s" ] || continue
    if grep -q 'ro\.product\.\(device\|model\|name\)' "$d/$s" 2>/dev/null; then
      warn "命中: $d/$s"
      grep -n 'ro\.product\.' "$d/$s" | head -5
      FOUND=1
    fi
  done
  # PIF / 指纹类模块常见配置
  for c in pif.json custom.pif.json pif.prop; do
    [ -f "$d/$c" ] && { warn "发现指纹配置: $d/$c"; grep -qE 'warsaw|2604FRK1EC|missi' "$d/$c" 2>/dev/null && warn "  -> 内含 warsaw/2604FRK1EC/missi，就是它"; FOUND=1; }
  done
done
[ "$FOUND" = "0" ] && ok "模块脚本里没找到直接写入（可能是 App 内配置或第三方一键脚本）"
info "另外检查: /data/adb/service.d/ 与 /data/adb/post-fs-data.d/"
for d in /data/adb/service.d /data/adb/post-fs-data.d; do
  [ -d "$d" ] || continue
  for s in "$d"/*; do
    [ -f "$s" ] || continue
    grep -q 'ro\.product\.\(device\|model\|name\)' "$s" 2>/dev/null && { warn "命中: $s"; grep -n 'ro\.product\.' "$s" | head -5; FOUND=1; }
  done
done

# ---------- 6. 持久化 ----------
hr
say "5) 开机自动对齐"
hr
SD=/data/adb/service.d
if [ "$DO_WRITE" = "1" ] && [ -n "$RP" ]; then
  mkdir -p "$SD" 2>/dev/null
  if [ -d "$SD" ] && { : > "$SD/.dk_chk" 2>/dev/null; }; then
    rm -f "$SD/.dk_chk" 2>/dev/null
    {
      printf '%s\n' '#!/system/bin/sh'
      printf '%s\n' '# 由 duck_props_fix.sh 生成：开机对齐 ro.product.* 与 Build.*'
      printf '%s\n' 'sleep 8'
      printf '%s\n' "$RP -n ro.product.device $REAL_DEVICE"
      printf '%s\n' "$RP -n ro.product.model  $REAL_MODEL"
      printf '%s\n' "$RP -n ro.product.name   $REAL_NAME"
    } > "$SD/duck_props_boot.sh"
    chmod 755 "$SD/duck_props_boot.sh" 2>/dev/null
    ok "已安装: $SD/duck_props_boot.sh"
    info "注意：若源头模块在 post-fs-data 阶段写入，本脚本 sleep 8 后覆盖，应能生效"
  else
    warn "无法写入 $SD"
  fi
fi

# ---------- 汇总 ----------
hr
say "结果"
hr
say "  体检矛盾 : $MISMATCH 项"
say "  目标值   : $REAL_DEVICE / $REAL_MODEL / $REAL_NAME"
if [ "$FOUND" = "1" ]; then
  info "已定位源头（见上方 [!!]），建议直接改源头配置，比开机脚本更稳"
else
  info "未定位到源头，靠 duck_props_boot.sh 开机覆盖兜底"
fi
say ""
say "下一步："
say "  1. 重扫 Duck -> System Properties 应从 DANGER 转 CLEAR"
say "  2. 重启后再扫一次 -> 确认开机脚本确实生效"
say "  3. 若重启后复发 -> 说明源头在 App 内配置，按第 4 节提示去关掉"
say ""
say "撤销："
say "  rm -f $SD/duck_props_boot.sh"
[ -n "$BK" ] && say "  原值备份: $BK"
say ""
