#!/system/bin/sh
MODDIR=${0%/*}
SYS=/sys/kernel/mm/memcomp
CFG=/data/adb/memcomp/config
LOG=/data/adb/memcomp/memcomp.log
SWAPFILE=/data/adb/memcomp/swapfile
ZMSB_DEV=
ZMSB_LOOP=

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
cfg() { sed -n "s/^$1=//p" "$CFG" 2>/dev/null | head -1; }

[ -d "$SYS" ] || { log "no memcomp sysfs, skip"; exit 0; }

log "boot: model=$(getprop ro.product.model 2>/dev/null) kernel=$(uname -r 2>/dev/null)"

zmsb_debugfs() {
  mount -t debugfs none /sys/kernel/debug 2>/dev/null
  [ -d /sys/kernel/debug/zmsb ] || return 1
  [ -e /sys/kernel/debug/zmsb/start ] || return 1
  echo 1 > /sys/kernel/debug/zmsb/start 2>/dev/null
  return 0
}

zmsb_node() {
  ZMSB_DEV=
  for d in /dev/block/zmsb0 /dev/zmsb0; do
    [ -b "$d" ] && ZMSB_DEV=$d
  done
  [ -n "$ZMSB_DEV" ] && return 0
  [ -r /sys/block/zmsb0/dev ] || return 1
  dev=$(cat /sys/block/zmsb0/dev 2>/dev/null)
  major=${dev%%:*}; minor=${dev##*:}
  [ -n "$major" ] && [ -n "$minor" ] || return 1
  mknod /dev/zmsb0 b "$major" "$minor" 2>/dev/null || return 1
  chmod 660 /dev/zmsb0 2>/dev/null
  ZMSB_DEV=/dev/zmsb0
}

# Find an existing loop backed by zmsb0, or attach a free loop to it.
zmsb_loop_attach() {
  ZMSB_LOOP=
  for l in /dev/block/loop*; do
    [ -b "$l" ] || continue
    if losetup "$l" 2>/dev/null | grep -q 'zmsb0'; then
      ZMSB_LOOP=$l
      return 0
    fi
  done
  ZMSB_LOOP=$(losetup -f 2>/dev/null)
  [ -n "$ZMSB_LOOP" ] || return 1
  losetup "$ZMSB_LOOP" "$ZMSB_DEV" 2>/dev/null || { ZMSB_LOOP=; return 1; }
  return 0
}

setup_zmsb() {
  [ "$(cfg zmsb_enable)" = "1" ] || { log "zmsb: disabled"; return 0; }
  if [ ! -b /dev/block/zmsb0 ] && [ ! -b /dev/zmsb0 ]; then
    zmsb_debugfs || true
    i=0
    while [ $i -lt 20 ]; do
      [ -b /dev/block/zmsb0 ] && break
      sleep 1
      i=$((i + 1))
    done
  fi
  zmsb_node || { log "zmsb: device not found"; return 0; }
  if [ "$(cfg zmsb_loop)" = "1" ]; then
    # baseband_guard 也会拒绝 mkswap 写 loop（dev=7:400），所以先由内核
    # debugfs format 把 swap header 写进 zmsb0，再挂 loop，swapon 只读。
    if [ -e /sys/kernel/debug/zmsb/format ]; then
      echo 1 > /sys/kernel/debug/zmsb/format 2>/dev/null || {
        log "zmsb: format failed"; return 0; }
    fi
    zmsb_loop_attach || { log "zmsb: loop attach failed"; return 0; }
    if grep -q "^$ZMSB_LOOP " /proc/swaps 2>/dev/null; then
      log "zmsb: loop already active $ZMSB_LOOP"
      return 0
    fi
    if [ ! -e /sys/kernel/debug/zmsb/format ]; then
      mkswap "$ZMSB_LOOP" >/dev/null 2>&1 || { log "zmsb: mkswap loop failed"; return 0; }
    fi
    if swapon "$ZMSB_LOOP" 2>>"$LOG"; then
      log "zmsb: loop enabled $ZMSB_LOOP -> $ZMSB_DEV"
    else
      log "zmsb: loop swapon failed"
    fi
    return 0
  fi
  if grep -q "^$ZMSB_DEV " /proc/swaps 2>/dev/null; then
    log "zmsb: already active $ZMSB_DEV"
    return 0
  fi
  # Oplus baseband_guard 会拒绝用户态 mkswap 写 zmsb0；优先用内核 debugfs
  # format 写 swap header，旧内核才回退 mkswap。
  if [ -e /sys/kernel/debug/zmsb/format ]; then
    echo 1 > /sys/kernel/debug/zmsb/format 2>/dev/null || {
      log "zmsb: format failed"
      return 0
    }
  else
    mkswap "$ZMSB_DEV" >/dev/null 2>&1 || { log "zmsb: mkswap failed"; return 0; }
  fi
  if swapon "$ZMSB_DEV" 2>>"$LOG"; then
    log "zmsb: enabled $ZMSB_DEV ($(cat /sys/block/zmsb0/size 2>/dev/null) sectors)"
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

# ZMSB block device disabled: ZMS+HDDC is a dormant helper library only.
# setup_zmsb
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
