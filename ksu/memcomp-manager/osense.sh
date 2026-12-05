#!/system/bin/sh
# Sourced helper: bind-mount a memcomp-friendly copy of the vendor OSense profile.
# Caller must set MODDIR and LOG.
OSENSE_PROFILE=${OSENSE_PROFILE:-/my_stock/etc/extension/sys_osense_memory_config.xml}

osense_log() {
  echo "$(date '+%F %T') osense: $*" >> "${LOG:-/data/adb/memcomp/memcomp.log}"
}

osense_warn() {
  [ -n "$OSENSE_WARNED" ] && return 0
  OSENSE_WARNED=1
  osense_log "$*"
}

osense_mounted() {
  awk -v p="$OSENSE_PROFILE" '$5 == p { found = 1 } END { exit !found }' \
    /proc/self/mountinfo 2>/dev/null
}

apply_osense() {
  [ "$OSENSE_COMPAT" = "1" ] && return 0
  if [ ! -r "$OSENSE_PROFILE" ]; then
    osense_warn "profile not readable, skip"
    return 0
  fi
  if osense_mounted; then
    return 0
  fi

  tmp=$(mktemp /dev/memcomp_osense.XXXXXX) || { osense_warn "mktemp failed"; return 0; }
  if ! cp -a --preserve=all "$OSENSE_PROFILE" "$tmp" 2>/dev/null; then
    if ! cp -a "$OSENSE_PROFILE" "$tmp"; then
      osense_warn "copy failed"
      rm -f "$tmp"
      return 0
    fi
  fi
  # toybox chcon has no --reference; copy the context explicitly.
  ctx=$(ls -Z "$OSENSE_PROFILE" 2>/dev/null | awk '{print $1}')
  chcon "$ctx" "$tmp" 2>/dev/null || chcon u:object_r:system_file:s0 "$tmp" 2>/dev/null

  if ! awk -f "$MODDIR/osense.awk" "$OSENSE_PROFILE" > "$tmp"; then
    osense_warn "unrecognized profile, skip"
    rm -f "$tmp"
    return 0
  fi

  if cmp -s "$OSENSE_PROFILE" "$tmp"; then
    OSENSE_COMPAT=1
    osense_log "already compatible, skip"
    rm -f "$tmp"
    return 0
  fi

  if mount --bind "$tmp" "$OSENSE_PROFILE"; then
    OSENSE_WARNED=""
    osense_log "applied compatibility profile"
  else
    osense_warn "bind mount failed"
    rm -f "$tmp"
  fi
}
