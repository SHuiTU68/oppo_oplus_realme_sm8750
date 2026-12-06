#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log
SWAPFILE=/data/adb/memcomp/swapfile
ZMSB_DEV=

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
cfg() { sed -n "s/^$1=//p" "$CFG" 2>/dev/null | head -1; }

[ -d "$SYS" ] || { log "no memcomp sysfs, skip"; exit 0; }

log "boot: model=$(getprop ro.product.model 2>/dev/null) kernel=$(uname -r 2>/dev/null)"

setup_zmsb() {
  [ "$(cfg zmsb_enable)" = "1" ] || { log "zmsb: disabled"; return 0; }
  for d in /dev/block/zmsb0 /dev/zmsb0; do
    [ -b "$d" ] && ZMSB_DEV=$d
  done
  [ -n "$ZMSB_DEV" ] || { log "zmsb: device not found"; return 0; }
  if grep -q "^$ZMSB_DEV " /proc/swaps 2>/dev/null; then
    log "zmsb: already active $ZMSB_DEV"
    return 0
  fi
  mkswap "$ZMSB_DEV" >/dev/null 2>&1 || { log "zmsb: mkswap failed"; return 0; }
  if swapon "$ZMSB_DEV" 2>>"$LOG"; then
    log "zmsb: enabled $ZMSB_DEV"
  else
    log "zmsb: swapon failed"
  fi
}

setup_swap() {
  [ "$(cfg zmsb_enable)" = "1" ] && { log "swapfile: skipped (zmsb)"; return 0; }
  [ "$(cfg swapfile_enable)" = "1" ] || { log "swapfile: disabled"; return 0; }
  mb=$(cfg swapfile_mb)
  case "$mb" in ''|*[!0-9]*) mb=2048 ;; esac
  [ "$mb" -ge 128 ] 2>/dev/null || mb=2048
  size=$((mb * 1048576))

  if grep -q "^$SWAPFILE " /proc/swaps 2>/dev/null; then
    cur=$(stat -c%s "$SWAPFILE" 2>/dev/null)
    [ "$cur" = "$size" ] && { log "swapfile: already active ${mb}MiB"; return 0; }
    swapoff "$SWAPFILE" 2>/dev/null
  fi

  if [ ! -f "$SWAPFILE" ] || [ "$(stat -c%s "$SWAPFILE" 2>/dev/null)" != "$size" ]; then
    rm -f "$SWAPFILE"
    if ! dd if=/dev/zero of="$SWAPFILE" bs=1M count="$mb" 2>/dev/null; then
      log "swapfile: dd ${mb}MiB failed"
      rm -f "$SWAPFILE"
      return 0
    fi
    chmod 600 "$SWAPFILE"
    if ! mkswap "$SWAPFILE" >/dev/null 2>&1; then
      log "swapfile: mkswap failed"
      rm -f "$SWAPFILE"
      return 0
    fi
  fi

  if swapon "$SWAPFILE" 2>>"$LOG"; then
    log "swapfile: ${mb}MiB enabled"
  else
    log "swapfile: swapon failed"
  fi
}

setup_zmsb
setup_swap

# ZMS 块后端：只准备镜像/loop，内核 zms_blkdev 还没消费；
# zms_loop_enable=1 时才创建，默认关闭避免无意义占用。
if [ -f "$MODDIR/zms-loop.sh" ]; then
  . "$MODDIR/zms-loop.sh"
  zms_setup_loop || log "zms: loop 未启用或准备失败"
fi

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
