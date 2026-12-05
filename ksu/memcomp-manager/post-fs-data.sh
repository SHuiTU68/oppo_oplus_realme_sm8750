#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

[ -d "$SYS" ] || { log "no memcomp sysfs, skip"; exit 0; }

log "boot: model=$(getprop ro.product.model 2>/dev/null) kernel=$(uname -r 2>/dev/null)"

want=$(sed -n 's/^compressor=//p' "$CFG" 2>/dev/null | head -1)
cur=$(cat "$SYS/compressor" 2>/dev/null)
[ -n "$want" ] && [ "$want" != "$cur" ] && {
  echo "$want" > "$SYS/compressor" 2>/dev/null
  log "compressor: $cur -> $(cat "$SYS/compressor" 2>/dev/null)"
}

lim=$(sed -n 's/^limit_mb=//p' "$CFG" 2>/dev/null | head -1)
case "$lim" in
  ''|*[!0-9]*) ;;
  *)
    if [ -e "$SYS/limit_mb" ]; then
      curlim=$(cat "$SYS/limit_mb" 2>/dev/null)
      [ "$lim" = "$curlim" ] || {
        echo "$lim" > "$SYS/limit_mb" 2>/dev/null
        log "limit_mb: $curlim -> $(cat "$SYS/limit_mb" 2>/dev/null)"
      }
    else
      log "limit_mb: 内核没有 limit_mb 节点（旧内核？）"
    fi
    ;;
esac
exit 0
