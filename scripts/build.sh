#!/usr/bin/env sh
# 打包模块 zip。只收运行时需要的文件，tools/ scripts/ 等开发目录不进入安装包。
set -e
cd "$(dirname "$0")/.."

VER="$(sed -n 's/^version=v//p' module.prop)"
[ -n "$VER" ] || { echo "module.prop 里没有 version="; exit 1; }
OUT="../LuciferVeil-v${VER}.zip"

rm -f "$OUT"
zip -qr "$OUT" . \
    -x '.git/*' -x '.git' \
    -x 'tools/*' -x 'scripts/*' \
    -x '.gitignore' -x '*.zip'

echo "== 打包完成 =="
echo "输出: $OUT"
echo "大小: $(wc -c < "$OUT") 字节"
echo
unzip -l "$OUT" | tail -4
echo
echo "SHA-256:"
sha256sum "$OUT" 2>/dev/null || shasum -a 256 "$OUT"
