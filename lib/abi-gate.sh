#!/usr/bin/env bash
# =============================================================================
# abi-gate.sh — 刷机之前，离线判断「新内核能不能加载原厂 vendor 模块」
#
# 背景
#   本项目只替换 boot.img 里的 Image，vendor_boot / vendor_dlkm 里仍然是一加
#   预编译的 .ko。模块能否加载，由内核 kernel/module/version.c 决定：
#
#     1. check_modstruct_version()  先校验 module_layout 的 CRC。
#        不过 → 所有模块一律拒绝，表现为开机第一屏循环重启。
#     2. check_version()            逐个校验模块 import 的符号 CRC。
#        不过 → 该模块拒绝加载（"disagrees about version of symbol"）。
#
#   注意 vermagic 的版本号**不是**关卡。same_magic() 在模块带 __versions 时
#   会跳过第一个空格之前的全部内容，只比较 SMP/preempt/mod_unload/modversions
#   这些标志位。所以 6.6.118 的模块可以加载到 6.6.156 的内核上。
#
# 用法
#   ./abi-gate.sh <out目录> <原厂模块目录 或 vendor_abi.tsv> [真机 uname -r]
#
# 例
#   cd common
#   ../lib/abi-gate.sh out ../vendor_abi.tsv \
#       "6.6.118-android15-8-o-g958f1e2e0ae5-4k"
#
# 依赖: kmod（modprobe / modinfo）。ubuntu-24.04 runner 自带。
# 退出码: 0 = 兼容；1 = 有不兼容；2 = 用法/环境错误
# =============================================================================
set -uo pipefail

OUT=${1:-out}
ABI=${2:-}
STOCK_REL=${3:-}

red() { printf '\033[31m%s\033[0m\n' "$*"; }
grn() { printf '\033[32m%s\033[0m\n' "$*"; }
ylw() { printf '\033[33m%s\033[0m\n' "$*"; }
hdr() { printf '\n===== %s =====\n' "$*"; }

# --------------------------------------------------------------------------
# 0. 环境检查
# --------------------------------------------------------------------------
[[ -d "$OUT" ]] || { red "找不到 out 目录: $OUT"; exit 2; }
if [[ -z "$ABI" || ( ! -d "$ABI" && ! -f "$ABI" ) ]]; then
    red "缺少原厂 ABI 数据"
    echo "用法: $0 <out目录> <原厂模块目录|vendor_abi.tsv> [真机 uname -r]"
    exit 2
fi

SYMVERS="$OUT/vmlinux.symvers"
if [[ ! -f "$SYMVERS" ]]; then
    red "缺少 $SYMVERS"
    echo "它由 modpost 在链接 vmlinux 时生成，跑过 make Image 就应该有。"
    echo "若确实没有，补跑: make -j\$(nproc) LLVM=1 ARCH=arm64 O=out vmlinux"
    exit 2
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --------------------------------------------------------------------------
# 1. 归一化原厂 ABI 数据 → m.verm（模块/vermagic）与 m.crc（模块/符号/CRC）
# --------------------------------------------------------------------------
hdr "读取原厂 ABI 数据"

if [[ -d "$ABI" ]]; then
    command -v modinfo  >/dev/null || { red "缺 modinfo（apt-get install -y kmod）"; exit 2; }
    command -v modprobe >/dev/null || { red "缺 modprobe（apt-get install -y kmod）"; exit 2; }
    : > "$TMP/abi.tsv"
    NKO=0
    while IFS= read -r ko; do
        r=${ko#"$ABI"/}
        vm=$(modinfo -F vermagic "$ko" 2>/dev/null | head -1)
        [[ -z "$vm" ]] && continue
        NKO=$((NKO + 1))
        printf 'M\t%s\t%s\n' "$r" "$vm" >> "$TMP/abi.tsv"
        modprobe --dump-modversions "$ko" 2>/dev/null \
            | awk -v m="$r" 'NF >= 2 { printf "V\t%s\t%s\t%s\n", m, $2, tolower($1) }' \
            >> "$TMP/abi.tsv"
    done < <(find "$ABI" -type f -name '*.ko' | sort)
    echo "来源: 模块目录，解析 $NKO 个 .ko"
else
    cp "$ABI" "$TMP/abi.tsv"
    echo "来源: 预提取的 TSV ($(basename "$ABI"))"
fi

grep -P '^M\t' "$TMP/abi.tsv" | cut -f2,3     > "$TMP/m.verm" || true
grep -P '^V\t' "$TMP/abi.tsv" | cut -f2,3,4   > "$TMP/m.crc"  || true

NMOD=$(wc -l < "$TMP/m.verm")
NCRC=$(wc -l < "$TMP/m.crc")
echo "模块数: $NMOD    import 记录: $NCRC"
[[ "$NMOD" -eq 0 ]] && { red "没解析出任何模块"; exit 2; }

# --------------------------------------------------------------------------
# 2. 内核版本
# --------------------------------------------------------------------------
UREL="$OUT/include/generated/utsrelease.h"
KREL=""
[[ -f "$UREL" ]] && KREL=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"/\1/p' "$UREL" | head -1)

hdr "内核信息"
echo "内核版本 (uname -r): ${KREL:-<未找到>}"
[[ -n "$STOCK_REL" ]] && echo "原厂模块 vermagic  : ${STOCK_REL}"

# --------------------------------------------------------------------------
# 3. 检查一：vermagic（只比标志位，与 same_magic() 一致）
# --------------------------------------------------------------------------
hdr "检查 1/3 — vermagic 标志位"

VMBAD=0
if [[ -n "$KREL" ]]; then
    VMBAD=$(awk -F'\t' -v eff="$KREL" '
        {
            a = $2; b = eff
            i = index(a, " "); if (i > 0) a = substr(a, i)
            i = index(b, " "); if (i > 0) b = substr(b, i)
            if (a != b) c++
        }
        END { print c+0 }' "$TMP/m.verm")

    if [[ "$VMBAD" -eq 0 ]]; then
        grn "全部 $NMOD 个模块的标志位一致"
        echo "  （版本号按 same_magic() 逻辑被内核忽略，6.6.118 → 6.6.156 不受影响）"
    else
        red "$VMBAD / $NMOD 个模块的标志位不一致，check_modinfo 会拒绝加载"
        awk -F'\t' -v eff="$KREL" '
            {
                a = $2; b = eff
                i = index(a, " "); if (i > 0) a = substr(a, i)
                i = index(b, " "); if (i > 0) b = substr(b, i)
                if (a != b) { print "  模块: " a; print "  内核: " b; print "  " $1; c++ }
                if (c >= 3) exit
            }' "$TMP/m.verm"
        echo "  多半是 SMP / preempt / modversions 配置没对齐。"
    fi
else
    ylw "读不到内核版本号，跳过"
fi

# --------------------------------------------------------------------------
# 4. 检查二/三：符号存在性 + CRC
# --------------------------------------------------------------------------
hdr "检查 2/3 — 符号导出"
hdr "检查 3/3 — MODVERSIONS CRC"

awk -F'\t' '$1 ~ /^0x[0-9a-fA-F]+$/ && NF >= 2 { print $2 "\t" tolower($1) }' "$SYMVERS" \
    | sort -u > "$TMP/k.crc"
KEXP=$(wc -l < "$TMP/k.crc")
echo "新内核导出符号: $KEXP 个"

awk -F'\t' '
    NR == FNR { kcrc[$1] = $2; next }
    {
        m = $1; s = $2; c = $3
        if (!(s in kcrc))            { miss[s] = 1; mc[s] = m }
        else if (kcrc[s] != c)       { bad[s] = 1; mcc[s] = c; mc[s] = m; nbad[s]++ }
    }
    END {
        nm = 0; nb = 0
        for (s in miss) nm++
        for (s in bad)  nb++
        printf "%d %d\n", nm, nb

        if ("module_layout" in kcrc) {
            if ("module_layout" in bad)
                printf "MODULE_LAYOUT_MISMATCH %s %s\n", kcrc["module_layout"], mcc["module_layout"]
            else
                printf "MODULE_LAYOUT_OK %s\n", kcrc["module_layout"]
        }

        if (nm > 0) {
            print "--- 新内核未导出（模块 unknown symbol）---"
            for (s in miss) printf "%s\n", s
            print ""
        }
        if (nb > 0) {
            print "--- CRC 不一致（模块 disagrees about version of symbol）---"
            for (s in bad) printf "%s\tkernel=%s\tmodule=%s\tnmods=%d\n", s, kcrc[s], mcc[s], nbad[s]
            print ""
        }
    }
' "$TMP/k.crc" "$TMP/m.crc" > "$TMP/report.txt"

read -r MISSING BADCRC < <(head -1 "$TMP/report.txt")
MISSING=${MISSING:-0}; BADCRC=${BADCRC:-0}
tail -n +2 "$TMP/report.txt" > "$PWD/abi-report.txt"

ML_LINE=$(grep -m1 -E '^MODULE_LAYOUT_(OK|MISMATCH)' "$PWD/abi-report.txt" || true)
ML_BAD=0
case "$ML_LINE" in
    MODULE_LAYOUT_MISMATCH*) ML_BAD=1 ;;
esac

if [[ "$MISSING" -eq 0 ]]; then grn "没有缺失符号"
else red "缺失 $MISSING 个被模块依赖的导出符号"; fi

if [[ "$BADCRC" -eq 0 ]]; then grn "CRC 全部一致"
else red "$BADCRC 个导出符号的 CRC 与原厂不一致"; fi

# module_layout 单列，因为它一挂就全军覆没
echo ""
if [[ -n "$ML_LINE" ]]; then
    if [[ "$ML_BAD" -eq 1 ]]; then
        red "module_layout CRC 不一致 → 所有模块都会被拒绝（这是最致命的一条）"
        echo "  $ML_LINE"
        echo "  说明 6.6.118 → 6.6.156 之间 struct module / kernel_param /"
        echo "  kernel_symbol / tracepoint / modversion_info 被改过。"
    else
        grn "module_layout CRC 一致 → 至少模块能进入逐符号校验"
        echo "  $ML_LINE"
    fi
fi

if [[ "$MISSING" -gt 0 || "$BADCRC" -gt 0 ]]; then
    echo ""
    echo "前 10 条问题："
    grep -v -E '^MODULE_LAYOUT_' "$PWD/abi-report.txt" | grep -v '^---' | grep -v '^$' | head -10
    echo ""
    echo "完整清单: $PWD/abi-report.txt"
fi

# --------------------------------------------------------------------------
# 5. 结论
# --------------------------------------------------------------------------
hdr "结论"
FAIL=0
[[ "${VMBAD:-0}" -gt 0 ]] && FAIL=1
[[ "${MISSING:-0}" -gt 0 ]] && FAIL=1
[[ "${BADCRC:-0}" -gt 0 ]] && FAIL=1

if [[ "$FAIL" -eq 0 ]]; then
    grn "PASS — ABI 兼容，可以刷机验证"
    exit 0
fi

red "FAIL — 现在刷机必然 bootloop"
[[ "$ML_BAD" -eq 1 ]] && echo "  优先修 module_layout，它不修则所有模块都加载不了"
echo "  其余见 abi-report.txt，修法参考 LTS-6.6.156-PLAN.md §5"
exit 1
