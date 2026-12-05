#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
. "$MODDIR/osense.sh"

[ -d "$SYS" ] || { log "no memcomp sysfs, skip"; exit 0; }

log "boot: model=$(getprop ro.product.model 2>/dev/null) kernel=$(uname -r 2>/dev/null)"

# 先屏蔽 OSense 中会干扰 memcomp 的三个开关，再处理压缩算法。
apply_osense

want=$(sed -n 's/^compressor=//p' "$CFG" 2>/dev/null | head -1)
cur=$(cat "$SYS/compressor" 2>/dev/null)
[ -n "$want" ] && [ "$want" != "$cur" ] && {
  echo "$want" > "$SYS/compressor" 2>/dev/null
  log "compressor: $cur -> $(cat "$SYS/compressor" 2>/dev/null)"
}
exit 0
