#!/system/bin/sh
# Maple Detector 定位脚本 v3（只读，不删任何东西）
# 针对截图两条：零宽目录 / SMAPS Zygisk unhook 脏页
# 用法: su -c 'sh /sdcard/maple_probe_v3.sh | tee /sdcard/maple_v3.txt'
say(){ printf '%s\n' "$@"; }

# ---- 不可见字符 UTF-8 字节（覆盖 HMA 可能用到的全部变体）----
ZWSP=$(printf '\342\200\213')  # U+200B
ZWNJ=$(printf '\342\200\214')  # U+200C
ZWJ=$(printf '\342\200\215')  # U+200D
LRM=$(printf '\342\200\216')  # U+200E
RLM=$(printf '\342\200\217')  # U+200F
LRE=$(printf '\342\200\252')  # U+202A
RLE=$(printf '\342\200\253')  # U+202B
PDF=$(printf '\342\200\254')  # U+202C
LRO=$(printf '\342\200\255')  # U+202D
RLO=$(printf '\342\200\256')  # U+202E
WJ=$(printf '\342\201\240')   # U+2060
LRI=$(printf '\342\201\246')  # U+2066
RLI=$(printf '\342\201\247')  # U+2067
FSI=$(printf '\342\201\250')  # U+2068
PDI=$(printf '\342\201\251')  # U+2069
BOM=$(printf '\357\273\277')  # U+FEFF
SHY=$(printf '\302\255')      # U+00AD

has_zw(){
  case "$1" in
    *"$ZWSP"*|*"$ZWNJ"*|*"$ZWJ"*|*"$LRM"*|*"$RLM"*|*"$LRE"*|*"$RLE"*|*"$PDF"*|*"$LRO"*|*"$RLO"*|*"$WJ"*|*"$LRI"*|*"$RLI"*|*"$FSI"*|*"$PDI"*|*"$BOM"*|*"$SHY"*) return 0;;
  esac
  return 1
}

say "===== [1] 零宽目录全盘定位（含内容 dump）====="
say "  扫描范围: /sdcard  /storage/emulated/0  /data/local/tmp  /data/adb"
for ROOT in /sdcard /storage/emulated/0 /data/local/tmp /data/adb; do
  [ -d "$ROOT" ] || continue
  find "$ROOT" 2>/dev/null | while read -r p; do
    if has_zw "$p"; then
      say "  [命中] $p"
      ls -ld "$p" 2>/dev/null | sed 's/^/    /'
      for f in "$p"/* "$p"/.[!.]*; do
        [ -e "$f" ] || continue
        case "$f" in */.|*/..) continue;; esac
        say "    └─ 文件: $f"
        if [ -f "$f" ]; then
          (strings "$f" 2>/dev/null || cat "$f" 2>/dev/null) | head -30 | sed 's/^/       /'
        fi
      done
    fi
  done
done

say ""
say "===== [2] HMA-OSS 安装/数据痕迹 ====="
find /sdcard /data/data /data/user/0 /data/adb -maxdepth 6 \
  \( -iname '*hidemyapplist*' -o -iname '*hma*' -o -iname '*tsng*' \) 2>/dev/null | head -40
pm list packages 2>/dev/null | grep -Ei 'hidemyapplist|tsng|hma' \
  || say "  (pm 查不到 HMA 包 —— 可能已卸载，但零宽残留仍可能被扫到)"

say ""
say "===== [3] SMAPS 脏页（Zygisk unhook 特征）====="
say "  截图里命中: libc.so / libandroid_runtime.so  Private_Dirty=4kB"
for pkg in com.maple.detect com.chunqiunativecheck com.eltavine.duckdetector; do
  for pid in $(pidof "$pkg" 2>/dev/null); do
    say "  [$pkg  PID $pid]"
    awk '
      /^[0-9a-f]+-[0-9a-f]+ / {
        if (inseg && dirty > 0) printf "    [脏页] %s Private_Dirty=%d kB\n", path, dirty
        inseg = ($2 == "r-xp" && $0 ~ /\.so/)
        if (inseg) { path = $6; dirty = 0 }
        next
      }
      inseg && /^Private_Dirty:/ { dirty = $2 }
      END { if (inseg && dirty > 0) printf "    [脏页] %s Private_Dirty=%d kB\n", path, dirty }
    ' /proc/$pid/smaps 2>/dev/null
  done
done

say ""
say "===== [4] 决定性处置 ====="
say "  【零宽·严重】"
say "    1) 删掉 [1] 命中的目录:  rm -rf '<命中路径>'"
say "    2) 卸载 HMA-OSS（它就是写零宽配置的工具），或至少把 Maple 移出生效列表"
say "    3) 以后别把 com.chunqiunativecheck / com.eltavine.duckdetector 加进任何隐藏黑名单"
say "  【SMAPS·可疑】"
say "    1) 把 com.maple.detect 加入 Zygisk(KSU Next) 排除列表 —— 不注入就没有 unhook 脏页"
say "    2) Zygisk-Next 关掉 unhook/匿名内存类优化选项后重启复扫"
say "    3) 仍命中且只想消项: 换官方 ZygiskSu / 标准 Zygisk"
