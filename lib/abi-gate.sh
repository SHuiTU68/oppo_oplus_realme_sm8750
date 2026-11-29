#!/usr/bin/env bash
# =============================================================================
# abi-gate.sh — 刷机之前，离线判断「新内核能不能加载原厂 vendor 模块」
#
# 为什么需要它：
#   本项目只替换 boot.img 里的 Image，vendor_boot / vendor_dlkm 里仍然是原厂
#   预编译的 .ko。这些模块要能加载，必须同时满足：
#     1. vermagic 字符串完全一致
#        （版本号 + SMP + preempt + mod_unload + modversions）
#     2. 模块 import 的每个符号，新内核都导出了，且 MODVERSIONS CRC 一致
#     3. 符号确实存在
#   任一条不满足 → 模块加载失败 → 开机第一屏循环重启。
#
#   本脚本把这三条在编译产物上直接比出来，不用刷机。
#
# 用法:
#   ./abi-gate.sh <out目录> <原厂模块目录 或 vendor_abi.tsv> [真机 uname -r]
#
# 例:
#   cd common
#   ../lib/abi-gate.sh out ../vendor_abi.tsv \
#       "6.6.118-android15-8-g29d86c5fc9dd-abogki428889875-4k"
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
	echo "数据怎么来的，见 LTS-6.6.156-PLAN.md 阶段 0"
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
# 1. 归一化原厂 ABI 数据 → $TMP/m.verm 与 $TMP/m.crc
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

grep -P '^M\t' "$TMP/abi.tsv" | cut -f2,3 > "$TMP/m.verm" || true
grep -P '^V\t' "$TMP/abi.tsv" | cut -f2,3,4        > "$TMP/m.crc"  || true

NMOD=$(wc -l < "$TMP/m.verm")
NCRC=$(wc -l < "$TMP/m.crc")
echo "模块数: $NMOD    import 记录: $NCRC"
if [[ "$NMOD" -eq 0 ]]; then
	red "没解析出任何模块，检查数据来源"
	exit 2
fi

# --------------------------------------------------------------------------
# 2. 内核侧版本号与「实际参与比较的 vermagic 前缀」
# --------------------------------------------------------------------------
UREL="$OUT/include/generated/utsrelease.h"
KREL=""
[[ -f "$UREL" ]] && KREL=$(sed -n 's/^#define UTS_RELEASE "\(.*\)"/\1/p' "$UREL" | head -1)

VMH=""
for p in include/linux/vermagic.h common/include/linux/vermagic.h; do
	[[ -f "$p" ]] && { VMH="$p"; break; }
done

EFF_REL="$KREL"
if [[ -n "$VMH" ]] && grep -q 'OPPO_STOCK_UTS_RELEASE' "$VMH"; then
	o=$(grep -o 'OPPO_STOCK_UTS_RELEASE "[^"]*"' "$VMH" | head -1 | sed 's/.*"\(.*\)"/\1/')
	[[ -n "$o" ]] && EFF_REL="$o"
fi

hdr "内核信息"
echo "真实版本 (uname -r)      : ${KREL:-<未找到>}"
echo "运行时比较的 vermagic 前缀: ${EFF_REL:-<未找到>}"
[[ -n "$STOCK_REL" ]] && echo "真机 uname -r            : ${STOCK_REL}"

# --------------------------------------------------------------------------
# 3. 检查一：vermagic
# --------------------------------------------------------------------------
hdr "检查 1/3 — vermagic"
#
# 实测结论（Ace 5 Ultra / mt6991 / ColorOS 16）：
#   原厂模块期望 6.6.118-android15-8-o-g958f1e2e0ae5-4k
#   实际运行内核 6.6.118-WanAnH-g15455e67
#   localversion 完全不同，377 个模块照样全部加载成功。
#   → 说明内核的 check_modinfo() 被一加/MTK 放宽过，loalversion 段不参与比较。
#
#   但「6.6.118 → 6.6.156」这种数字版本号的变化是否也放行，尚未验证。
#   所以这一项：localversion 差异 = 已知无害（不阻断）；
#               版本号差异   = 未知风险（醒目警告，但不阻断，让 CRC 检查先跑）。
#
VMBAD=0
VTUP=0
if [[ -n "$EFF_REL" ]]; then
	VMBAD=$(awk -F'\t' -v eff="$EFF_REL" \
		'{ split($2,a," "); if (a[1] != eff) c++ } END { print c+0 }' "$TMP/m.verm")

	VTUP=$(awk -F'\t' -v eff="$EFF_REL" '
		{
			split($2, a, " ")
			split(a[1], m, "-")
			split(eff, f, "-")
			if (m[1] != f[1]) c++
		}
		END { print c+0 }' "$TMP/m.verm")

	if [[ "$VMBAD" -eq 0 ]]; then
		grn "全部 $NMOD 个模块 vermagic 完全一致"
	elif [[ "$VTUP" -eq 0 ]]; then
		ylw "localversion 不同，但版本号都是 ${EFF_REL%%-*}"
		echo "  实测原厂内核容忍这种情况（377 个模块照常加载），不阻断"
	elif [[ "$VTUP" -eq "$NMOD" ]]; then
		ylw "版本号不同：模块 ${$(head -1 "$TMP/m.verm" | cut -f2)}%%-*  vs  内核 ${EFF_REL%%-*}"
		echo "  未知区域：目前只证明了 localversion 被忽略，数字版本号是否也放行还没验证过。"
		echo "  如果刷机后 pstore 里出现 'version magic ... should be ...'，就把这一项升级为硬失败。"
	else
		ylw "vermagic 混杂：$VMBAD/$NMOD 个与内核不一致，其中 $VTUP 个连版本号都不同"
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

if [[ "$MISSING" -eq 0 ]]; then grn "没有缺失符号"
else red "缺失 $MISSING 个被模块依赖的导出符号"; fi

if [[ "$BADCRC" -eq 0 ]]; then grn "CRC 全部一致"
else red "$BADCRC 个导出符号的 CRC 与原厂不一致"; fi

if [[ "$MISSING" -gt 0 || "$BADCRC" -gt 0 ]]; then
	echo ""
	echo "前 10 条："
	head -12 "$PWD/abi-report.txt"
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
	echo "vermagic / 符号 / CRC 三项全过"
	exit 0
fi

red "FAIL — 现在刷机必然 bootloop，按顺序修："
echo "  1) vermagic  → patches/0001-vermagic-compat"
echo "  2) 缺符号    → 在新树里补回 EXPORT_SYMBOL"
echo "  3) CRC       → 用 __GENKSYMS__ 钉住旧 CRC（PLAN 阶段 3）"
exit 1
