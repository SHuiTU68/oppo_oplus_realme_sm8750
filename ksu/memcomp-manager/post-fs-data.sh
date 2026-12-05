#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log

[ -d "$SYS" ] || { echo "no memcomp sysfs" >> "$LOG"; exit 0; }

want=$(sed -n 's/^compressor=//p' "$CFG" 2>/dev/null | head -1)
cur=$(cat $SYS/compressor 2>/dev/null)
echo "$(date '+%F %T') boot: want=${want:-unset} current=$cur" >> "$LOG"

[ -n "$want" ] && [ "$want" != "$cur" ] && {
  echo "$want" > $SYS/compressor 2>/dev/null
  echo "$(date '+%F %T') switched to $(cat $SYS/compressor)" >> "$LOG"
}
