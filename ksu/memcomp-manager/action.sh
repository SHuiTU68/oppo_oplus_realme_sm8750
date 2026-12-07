#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
LOG=/data/adb/memcomp/memcomp.log
MGLRU=/sys/kernel/mm/lru_gen/enabled

[ -d "$SYS" ] || { echo "当前内核不支持 memcomp"; exit 0; }

echo "=== Memcomp 状态 ==="
echo "compressor: $(cat $SYS/compressor 2>/dev/null)"
set -- $(cat $SYS/stat 2>/dev/null)
[ -n "$1" ] && echo "原始/压缩/占用: $1 / $2 / $3 bytes"
[ "$2" -gt 0 ] 2>/dev/null && echo "压缩比: $(( $1 / $2 )):1"
if [ -e "$SYS/limit_mb" ]; then
  echo "池上限: $(cat "$SYS/limit_mb" 2>/dev/null) MiB (0=不限)"
  [ -n "$3" ] && echo "池占用: $(( $3 / 1048576 )) MiB / $(cat "$SYS/limit_mb" 2>/dev/null) MiB"
fi

echo
echo "=== 冷页回写 / swap ==="
if [ -r /proc/swaps ]; then
  cat /proc/swaps
  echo "loop:"
  losetup -a 2>/dev/null | grep 'zmsb0' || echo "  (none)"
  if grep -q 'zmsb0' /proc/swaps 2>/dev/null; then
    echo "zmsb: 已作为 swap 启用"
    [ -r /sys/block/zmsb0/size ] && echo "zmsb 容量: $(( $(cat /sys/block/zmsb0/size) / 2 )) KiB"
  elif [ -b /dev/block/zmsb0 ] || [ -b /dev/zmsb0 ]; then
    echo "zmsb: 设备存在，未 swapon"
  else
    echo "zmsb: 未就绪（内核需 zmsb25+，debugfs start 后才出现）"
  fi
else
  echo "swap: /proc/swaps 不可读"
fi

echo
echo "=== 厂商干扰防护 ==="
echo "MGLRU: $(cat "$MGLRU" 2>/dev/null || echo n/a)"
PROFILE=/my_stock/etc/extension/sys_osense_memory_config.xml
if [ -f "$MODDIR/system/my_stock/etc/extension/sys_osense_memory_config.xml" ]; then
  echo "NoMount 用 OSense 副本: 已生成（system/my_stock）"
else
  echo "NoMount 用 OSense 副本: 未生成"
fi
if [ -r "$PROFILE" ]; then
  echo "OSense true 开关: $(grep -c 'value="true"' "$PROFILE" 2>/dev/null) 个"
fi
for k in vm.swappiness vm.watermark_scale_factor vm.page-cluster; do
  p="/proc/sys/$(echo "$k" | tr '.' '/')"
  printf '  %-28s %s\n' "$k" "$(cat "$p" 2>/dev/null)"
done

echo
echo "=== ZMS / kcompressd ==="
ZMS_LOOP_FILE=/data/adb/memcomp/zms_loop
if [ -f "$ZMS_LOOP_FILE" ]; then
  dev=$(cat "$ZMS_LOOP_FILE" 2>/dev/null)
  echo "loop: ${dev:-?}"
  [ -b "$dev" ] && echo "loop 容量: $(( $(blockdev --getsize64 "$dev" 2>/dev/null) / 1048576 )) MiB" || echo "loop: 未就绪"
else
  echo "loop: 未启用（zms_loop_enable=0）"
fi
threads=""
for f in /proc/[0-9]*/task/[0-9]*/comm; do
  n=$(cat "$f" 2>/dev/null)
  case "$n" in kcompressd/*) threads="$threads $n" ;; esac
done
echo "kcompressd:${threads:- 未检测到（内核需 hddc6+）}"

echo
echo "=== 最近日志 ==="
tail -n 10 "$LOG" 2>/dev/null || echo "(暂无)"
