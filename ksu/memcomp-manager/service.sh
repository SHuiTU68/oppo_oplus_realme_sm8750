#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log

[ -d "$SYS" ] || exit 0
mon=$(sed -n 's/^monitor=//p' "$CFG" | head -1)
[ "$mon" = "1" ] || exit 0
iv=$(sed -n 's/^interval=//p' "$CFG" | head -1)
[ -n "$iv" ] || iv=300

while true; do
  sleep "$iv"
  set -- $(cat $SYS/stat 2>/dev/null)
  [ -n "$1" ] && {
    orig=$1; comp=$2
    [ "$comp" -gt 0 ] 2>/dev/null && \
      echo "$(date '+%F %T') codec=$(cat $SYS/compressor) orig=$orig comp=$comp ratio=$((orig / comp))" >> "$LOG"
  }
  # 日志轮转：超过 256 KiB 只留最后 200 行
  [ -f "$LOG" ] && [ $(wc -c < "$LOG") -gt 262144 ] && \
    tail -200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
done
