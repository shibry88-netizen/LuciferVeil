#!/system/bin/sh
# ============================================================
#  duck_fix.sh  v1.0
#  一键修复 Duck Detector 的 Bootloader / TEE 两张 DANGER 卡
# ------------------------------------------------------------
#  根因：ro.boot.vbmeta.digest 为空，而 TEE 侧有 attested
#        verifiedBootHash，两边对不上 -> Boot consistency Mismatch
#  做法：补写 digest（默认只改这一项），并安装开机自动重设
#  安全：写入前备份原值到 /sdcard/duck_fix_backup_<时间>.txt
#  执行：su -c 'sh /sdcard/duck_fix.sh'
# ============================================================

set -u

DEFAULT_DIGEST="408684937179b878f62478a0cc9c4d919f40c6fa654490f281d5879fd4af2c54"
FORCE_ALL=0
DO_WRITE=1
DIGEST=""
SRC=""
BAD=0
FIXED=0
RP=""

say(){  printf '%s\n' "$*"; }
ok(){   printf '  [ok] %s\n' "$*"; }
warn(){ printf '  [!!] %s\n' "$*"; }
info(){ printf '  [--] %s\n' "$*"; }
hr(){   printf '%s\n' "------------------------------------------------------------"; }

usage(){
  printf '%s\n' \
  "duck_fix.sh v1.0  -  修复 Duck Detector 的 Bootloader / TEE DANGER" \
  "" \
  "用法:" \
  "  sh duck_fix.sh              默认：补 digest + 装开机自启（推荐）" \
  "  sh duck_fix.sh -a           顺带把其余不安全的启动属性一并对齐" \
  "  sh duck_fix.sh -n           只体检，不写入任何东西" \
  "  sh duck_fix.sh -d <hex64>   手动指定 64 位 boot hash" \
  "  sh duck_fix.sh -h           显示帮助" \
  "" \
  "执行: su -c 'sh /sdcard/duck_fix.sh'"
}

# ---------- 工具函数 ----------
is_digest(){
  case "$1" in
    *[!0-9a-fA-F]*) return 1 ;;
  esac
  [ "${#1}" -eq 64 ]
}

read_bc_digest(){
  for _f in /proc/bootconfig /sys/kernel/bootconfig /proc/cmdline; do
    [ -r "$_f" ] || continue
    _v=$(tr -d ' \t\r' < "$_f" 2>/dev/null \
         | grep -o 'androidboot\.vbmeta\.digest=[^ ]*' 2>/dev/null \
         | head -1 | cut -d= -f2 | tr -d '"')
    if [ -n "$_v" ] && is_digest "$_v"; then
      printf '%s' "$_v"
      return 0
    fi
  done
  return 1
}

put_prop(){
  _k="$1"; _v="$2"
  if $RP -n "$_k" "$_v" >/dev/null 2>&1; then return 0; fi
  $RP --delete "$_k" >/dev/null 2>&1
  $RP -n "$_k" "$_v" >/dev/null 2>&1
}

treat(){
  _k="$1"; _e="$2"
  _c=$(getprop "$_k")
  if [ "$_c" = "$_e" ]; then
    ok "$_k = $_c"
    return 0
  fi
  if [ "$FORCE_ALL" = "1" ] && [ "$DO_WRITE" = "1" ] && [ -n "$RP" ]; then
    put_prop "$_k" "$_e"
    _n=$(getprop "$_k")
    if [ "$_n" = "$_e" ]; then
      ok "$_k : ${_c:-(空)} -> $_n"
      FIXED=$((FIXED+1))
    else
      warn "$_k : 写入失败（当前 ${_n:-(空)}）"
      BAD=$((BAD+1))
    fi
  else
    warn "$_k = ${_c:-(空)}   期望 $_e  [加 -a 自动修]"
    BAD=$((BAD+1))
  fi
}

# ---------- 解析参数 ----------
while [ $# -gt 0 ]; do
  case "$1" in
    -a|--all)     FORCE_ALL=1 ;;
    -n|--dry-run) DO_WRITE=0 ;;
    -d|--digest)  shift; DIGEST="${1:-}" ;;
    -h|--help)    usage; exit 0 ;;
    -*)           warn "未知参数: $1"; usage; exit 2 ;;
    *)            [ -z "$DIGEST" ] && DIGEST="$1" ;;
  esac
  shift
done

hr
say " duck_fix.sh  |  Duck Detector DANGER 修复"
hr

# ---------- 代码 0：环境自检 ----------
if [ "$(id -u 2>/dev/null)" != "0" ]; then
  warn "需要 root 权限"
  info "请改用: su -c 'sh $0'"
  exit 1
fi
ok "root 权限正常"

if ! command -v getprop >/dev/null 2>&1; then
  warn "找不到 getprop，当前不是 Android 环境"
  exit 1
fi

for p in "$(command -v resetprop 2>/dev/null)" \
         /data/adb/ksu/bin/resetprop \
         /data/adb/magisk/resetprop \
         /data/adb/ap/bin/resetprop \
         /data/adb/apd/bin/resetprop \
         /debug_ramdisk/resetprop \
         /sbin/resetprop; do
  if [ -n "$p" ] && [ -x "$p" ]; then RP="$p"; break; fi
done

if [ -n "$RP" ]; then
  ok "resetprop: $RP"
else
  warn "未找到 resetprop（KernelSU / Magisk / APatch 都应自带）"
  info "无法写入属性，只能做体检"
  DO_WRITE=0
fi

# ---------- 确定 digest 值与来源 ----------
if [ -n "$DIGEST" ]; then
  SRC="命令行参数"
fi
if [ -z "$DIGEST" ]; then
  V="$(read_bc_digest)"
  if [ -n "$V" ]; then DIGEST="$V"; SRC="bootconfig 真实 boot hash"; fi
fi
if [ -z "$DIGEST" ] && [ -r /data/adb/veil/vbmeta_digest ]; then
  V="$(head -1 /data/adb/veil/vbmeta_digest 2>/dev/null | tr -d ' \r\n')"
  if is_digest "$V"; then DIGEST="$V"; SRC="LuciferVeil 已保存的值"; fi
fi
if [ -z "$DIGEST" ]; then
  DIGEST="$DEFAULT_DIGEST"
  SRC="内置默认值（取自你的 Duck 报告）"
fi

if ! is_digest "$DIGEST"; then
  warn "digest 格式非法（需要 64 位 hex）: $DIGEST"
  exit 2
fi

# ---------- 备份 ----------
TS=$(date +%Y%m%d_%H%M%S 2>/dev/null || echo manual)
BK=""
for d in /sdcard /storage/emulated/0 /data/local/tmp .; do
  if [ -d "$d" ] && { : > "$d/.dk_chk" 2>/dev/null; }; then
    rm -f "$d/.dk_chk" 2>/dev/null
    BK="$d/duck_fix_backup_$TS.txt"
    break
  fi
done

if [ -n "$BK" ]; then
  {
    printf '%s\n' "== duck_fix backup $TS =="
    for k in ro.boot.vbmeta.digest ro.boot.vbmeta.device_state ro.boot.verifiedbootstate \
             ro.boot.flash.locked ro.boot.veritymode ro.secureboot.lockstate \
             ro.debuggable ro.secure ro.build.type ro.build.tags sys.oem_unlock_allowed; do
      printf '%s=%s\n' "$k" "$(getprop "$k")"
    done
  } > "$BK" 2>/dev/null && ok "原值已备份: $BK"
else
  warn "未找到可写目录，跳过备份"
fi

# ---------- 代码 1：体检 ----------
hr
say "1) 启动属性体检"
hr

D_BAD=0
cur_d=$(getprop ro.boot.vbmeta.digest)
if [ -z "$cur_d" ]; then
  warn "ro.boot.vbmeta.digest = (空)   <-- 两张 DANGER 的根因"
  BAD=$((BAD+1)); D_BAD=1
elif ! is_digest "$cur_d"; then
  warn "ro.boot.vbmeta.digest 格式异常: $cur_d"
  BAD=$((BAD+1)); D_BAD=1
else
  ok "ro.boot.vbmeta.digest = $cur_d"
fi

treat ro.boot.vbmeta.device_state locked
treat ro.boot.verifiedbootstate green
treat ro.boot.flash.locked 1
treat ro.boot.veritymode enforcing
treat ro.secureboot.lockstate locked
treat ro.debuggable 0
treat ro.secure 1
treat ro.build.type user
treat ro.build.tags release-keys
treat sys.oem_unlock_allowed 0

# ---------- 代码 2：写入 digest ----------
hr
say "2) 写入 boot hash"
hr
say "  写入值 : $DIGEST"
say "  来源   : $SRC"

if [ "$DO_WRITE" = "0" ]; then
  info "dry-run / 无 resetprop，跳过写入"
else
  if put_prop ro.boot.vbmeta.digest "$DIGEST"; then
    now=$(getprop ro.boot.vbmeta.digest)
    if [ "$now" = "$DIGEST" ]; then
      ok "写入成功，回读一致"
      if [ "$D_BAD" = "1" ]; then
        BAD=$((BAD-1)); D_BAD=0; FIXED=$((FIXED+1))
      fi
    else
      warn "写入后回读不一致: ${now:-(空)}"
    fi
  else
    warn "resetprop 写入失败（ro. 属性可能被保护）"
    info "可尝试: $RP -n ro.boot.vbmeta.digest $DIGEST"
  fi
fi

# ---------- 代码 3：开机持久化 ----------
hr
say "3) 开机自动重设"
hr
info "resetprop 改的是内存属性区，重启会恢复为空，必须做持久化"

SD=/data/adb/service.d
LM=/data/adb/modules/LuciferVeil
VEIL_OK=0
PERSIST=""
if [ "$DO_WRITE" = "1" ] && [ -n "$RP" ]; then
  # --- 优先：交给已安装的 LuciferVeil 开机补写 ---
  if [ -d "$LM" ] && [ -f "$LM/service.sh" ] && [ ! -f "$LM/disable" ]; then
    mkdir -p /data/adb/veil 2>/dev/null
    if printf '%s\n' "$DIGEST" > /data/adb/veil/vbmeta_digest 2>/dev/null; then
      VEIL_OK=1
      PERSIST="LuciferVeil"
      ok "已交给 LuciferVeil: /data/adb/veil/vbmeta_digest"
      info "开机由它的 service.sh 补写，本脚本不再另装 service.d（避免双份）"
      if [ -x "$LM/bin/luciferveil" ]; then
        if "$LM/bin/luciferveil" apply >/dev/null 2>&1; then
          ok "已执行 luciferveil apply（属性已同步一遍）"
        else
          info "luciferveil apply 未成功，但 digest 文件已写好，开机仍会生效"
        fi
      fi
    else
      warn "写入 /data/adb/veil 失败，回退到 service.d"
    fi
  elif [ -d "$LM" ] && [ -f "$LM/disable" ]; then
    warn "LuciferVeil 处于禁用状态（存在 disable 文件），它开机不会执行"
    info "改用 service.d 兜底"
  elif [ -d "$LM" ]; then
    warn "LuciferVeil 目录存在但缺 service.sh，无法靠它开机补写"
    info "改用 service.d 兜底"
  fi

  # --- 兜底：service.d ---
  if [ "$VEIL_OK" = "0" ]; then
    mkdir -p "$SD" 2>/dev/null
    if [ -d "$SD" ] && { : > "$SD/.dk_chk" 2>/dev/null; }; then
      rm -f "$SD/.dk_chk" 2>/dev/null
      {
        printf '%s\n' '#!/system/bin/sh'
        printf '%s\n' '# 由 duck_fix.sh 自动生成：开机补写 vbmeta.digest'
        printf '%s\n' '# 删除本文件即可取消（对应 duck_fix.sh 的"撤销"）'
        printf '%s\n' 'sleep 8'
        printf '%s\n' "$RP -n ro.boot.vbmeta.digest $DIGEST"
      } > "$SD/duck_digest_boot.sh"
      chmod 755 "$SD/duck_digest_boot.sh" 2>/dev/null
      PERSIST="service.d"
      ok "已安装: $SD/duck_digest_boot.sh"
    else
      warn "无法写入 $SD，重启后需手动重跑本脚本"
    fi
  fi
else
  info "跳过"
fi

# ---------- 汇总 ----------
hr
say "结果"
hr
say "  digest : $DIGEST"
say "  已修复 : $FIXED 项"
say "  仍异常 : $BAD 项"
if [ -n "$PERSIST" ]; then
  say "  持久化 : $PERSIST"
else
  say "  持久化 : 未安装（重启后会恢复为空）"
fi

if [ "$BAD" -eq 0 ]; then
  ok "所有受检启动属性均正常"
else
  if [ "$FORCE_ALL" = "0" ]; then
    info "其余异常项仅体检未修改，需要自动对齐请加 -a 重跑"
  else
    info "部分属性写入失败，见上方 [!!] 行"
  fi
fi

say ""
say "下一步："
say "  1. 直接重扫 Duck（属性即时生效）"
say "  2. Bootloader / TEE 两张 DANGER 应转绿"
say "  3. 重启后再扫一次，确认开机自启也生效"
say ""
say "撤销："
if [ "$PERSIST" = "LuciferVeil" ]; then
  say "  rm -f /data/adb/veil/vbmeta_digest     # 或 luciferveil set-digest 换回原值"
elif [ "$PERSIST" = "service.d" ]; then
  say "  rm -f $SD/duck_digest_boot.sh"
else
  say "  本次未安装持久化，重启即自动恢复"
fi
[ -n "$BK" ] && say "  原值备份: $BK"
say ""
