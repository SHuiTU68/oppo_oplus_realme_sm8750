#!/system/bin/sh
# 在安装时把当前 stock OSense profile 复制成模块内的 system/my_stock 副本。
# NoMount 元模块会在开机时把这个副本注入到 /my_stock/...，不需要 bind mount。
MODDIR=${0%/*}
STOCK=/my_stock/etc/extension/sys_osense_memory_config.xml
DEST="$MODDIR/system/my_stock/etc/extension/sys_osense_memory_config.xml"

[ -r "$STOCK" ] || exit 0

mkdir -p "${DEST%/*}" || exit 1
rm -f "$DEST.tmp"

if ! awk -f "$MODDIR/osense.awk" "$STOCK" > "$DEST.tmp"; then
    rm -f "$DEST.tmp"
    exit 1
fi

mv "$DEST.tmp" "$DEST" || { rm -f "$DEST.tmp"; exit 1; }
chmod 0644 "$DEST"
echo "OSENSE_META_OK"
