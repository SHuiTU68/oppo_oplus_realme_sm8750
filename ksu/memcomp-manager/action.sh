#!/system/bin/sh
SYS=/sys/kernel/mm/memcomp
[ -d "$SYS" ] || { echo "当前内核不支持 memcomp"; exit 0; }
echo "=== Memcomp 状态 ==="
echo "compressor: $(cat $SYS/compressor)"
set -- $(cat $SYS/stat)
[ -n "$1" ] && echo "原始/压缩/占用: $1 / $2 / $3 bytes"
[ "$2" -gt 0 ] 2>/dev/null && echo "压缩比: $(( $1 / $2 )):1"
echo
echo "=== 最近日志 ==="
tail -n 10 /data/adb/memcomp/memcomp.log 2>/dev/null || echo "(暂无)"
