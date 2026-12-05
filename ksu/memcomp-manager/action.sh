#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
LOG=/data/adb/memcomp/memcomp.log
MGLRU=/sys/kernel/mm/lru_gen/enabled
. "$MODDIR/osense.sh"

[ -d "$SYS" ] || { echo "当前内核不支持 memcomp"; exit 0; }

echo "=== Memcomp 状态 ==="
echo "compressor: $(cat $SYS/compressor 2>/dev/null)"
set -- $(cat $SYS/stat 2>/dev/null)
[ -n "$1" ] && echo "原始/压缩/占用: $1 / $2 / $3 bytes"
[ "$2" -gt 0 ] 2>/dev/null && echo "压缩比: $(( $1 / $2 )):1"

echo
echo "=== 厂商干扰防护 ==="
echo "MGLRU: $(cat "$MGLRU" 2>/dev/null || echo n/a)"
if osense_mounted; then
  echo "OSense: 已 bind-mount（三个 switch 已关闭）"
else
  echo "OSense: 未挂载（profile 不可读或不兼容）"
fi
for k in vm.swappiness vm.watermark_scale_factor vm.page-cluster; do
  p="/proc/sys/$(echo "$k" | tr '.' '/')"
  printf '  %-28s %s\n' "$k" "$(cat "$p" 2>/dev/null)"
done

echo
echo "=== 最近日志 ==="
tail -n 10 "$LOG" 2>/dev/null || echo "(暂无)"
