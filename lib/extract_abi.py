#!/usr/bin/env python3
"""
extract_abi.py — 从原厂 vendor 模块（.ko）提取 ABI 基线

输出 vendor_abi.tsv，格式与 tools/abi-gate.sh 约定一致：
    M<TAB><模块路径><TAB><vermagic>
    V<TAB><模块路径><TAB><符号名><TAB><0xCRC>

用法:
    python3 extract_abi.py <模块目录> [输出文件]
"""
import os
import struct
import sys

ELF_MAGIC = b"\x7fELF"


def parse_sections(data):
    if data[:4] != ELF_MAGIC or data[4] != 2:
        return None
    (e_shoff,) = struct.unpack_from("<Q", data, 0x28)
    (e_shentsize,) = struct.unpack_from("<H", data, 0x3A)
    (e_shnum,) = struct.unpack_from("<H", data, 0x3C)
    (e_shstrndx,) = struct.unpack_from("<H", data, 0x3E)
    if e_shoff == 0 or e_shnum == 0:
        return None
    shs = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        if off + 64 > len(data):
            return None
        name, typ, flags, addr, offset, size, link, info, align, entsize = \
            struct.unpack_from("<IIQQQQIIQQ", data, off)
        shs.append({"name": name, "offset": offset, "size": size})
    if e_shstrndx >= len(shs):
        return None
    st = shs[e_shstrndx]
    strtab = data[st["offset"]: st["offset"] + st["size"]]
    for s in shs:
        n = s["name"]
        end = strtab.find(b"\0", n)
        s["name_str"] = strtab[n:end].decode("utf-8", "replace") if end > n else ""
    return shs


def section_data(data, shs, want):
    for s in shs:
        if s["name_str"] == want:
            return data[s["offset"]: s["offset"] + s["size"]]
    return None


def parse_vermagic(data, shs):
    mi = section_data(data, shs, ".modinfo")
    if not mi:
        return None
    for chunk in mi.split(b"\0"):
        if chunk.startswith(b"vermagic="):
            return chunk[len(b"vermagic="):].decode("utf-8", "replace")
    return None


def _printable_ratio(raw):
    good = sum(1 for b in raw if 32 <= b < 127 or b == 0)
    return good / len(raw) if raw else 0.0


def parse_versions(data, shs):
    """__versions 里是 struct modversion_info { unsigned long crc; char name[56]; }
    64 位平台入口 64 字节。用可读性评分自动确认入口大小。"""
    ver = section_data(data, shs, "__versions")
    if not ver or len(ver) < 32:
        return []

    best = (0.0, 64)
    for entry in (64, 32, 40):
        if len(ver) < entry:
            continue
        n = len(ver) // entry
        sample = min(n, 64)
        score = 0.0
        for i in range(sample):
            base = i * entry
            name_off = entry - 56 if entry >= 56 else 8
            raw = ver[base + name_off: base + entry]
            score += _printable_ratio(raw)
        score = score / sample if sample else 0.0
        if score > best[0]:
            best = (score, entry)

    entry = best[1]
    out = []
    n = len(ver) // entry
    for i in range(n):
        base = i * entry
        (crc,) = struct.unpack_from("<Q", ver, base)
        crc &= 0xFFFFFFFF
        raw = ver[base + 8: base + entry]
        name = raw.split(b"\0")[0].decode("utf-8", "replace").strip()
        if name and all(33 <= ord(c) < 127 for c in name):
            out.append((name, crc))
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    root = sys.argv[1]
    outpath = sys.argv[2] if len(sys.argv) > 2 else "vendor_abi.tsv"

    kos = []
    for dirpath, _, files in os.walk(root):
        for f in sorted(files):
            if f.endswith(".ko"):
                kos.append(os.path.join(dirpath, f))
    kos.sort()

    if not kos:
        print("没有找到 .ko 文件", file=sys.stderr)
        return 2

    rows = []
    failed = []
    module_layout_crc = {}
    symbols = {}
    vermagics = {}

    for ko in kos:
        rel = os.path.relpath(ko, root)
        try:
            with open(ko, "rb") as fh:
                data = fh.read()
        except OSError as e:
            failed.append((rel, str(e)))
            continue
        shs = parse_sections(data)
        if shs is None:
            failed.append((rel, "不是 ELF64"))
            continue
        vm = parse_vermagic(data, shs)
        if vm:
            vermagics[vm] = vermagics.get(vm, 0) + 1
            rows.append("M\t%s\t%s" % (rel, vm))
        else:
            failed.append((rel, "无 vermagic"))
        for name, crc in parse_versions(data, shs):
            rows.append("V\t%s\t%s\t0x%08x" % (rel, name, crc))
            symbols.setdefault(name, set()).add(crc)
            if name == "module_layout":
                module_layout_crc[crc] = module_layout_crc.get(crc, 0) + 1

    with open(outpath, "w", encoding="utf-8") as fh:
        fh.write("\n".join(rows) + "\n")

    n_mod = sum(1 for r in rows if r.startswith("M\t"))
    n_ver = sum(1 for r in rows if r.startswith("V\t"))
    print("模块数          : %d" % n_mod)
    print("import 记录数   : %d" % n_ver)
    print("涉及的符号数    : %d" % len(symbols))
    print("输出            : %s" % outpath)
    if failed:
        print("解析失败        : %d" % len(failed))
        for r, e in failed[:5]:
            print("   %s  (%s)" % (r, e))

    print("\nvermagic 种类:")
    for vm, c in sorted(vermagics.items(), key=lambda x: -x[1]):
        print("   %-70s x%d" % (vm, c))

    print("\nmodule_layout CRC（所有模块应完全一致）:")
    for crc, c in sorted(module_layout_crc.items(), key=lambda x: -x[1]):
        print("   0x%08x  x%d" % (crc, c))

    multi = {s: v for s, v in symbols.items() if len(v) > 1}
    if multi:
        print("\n警告：同一符号出现多个 CRC（模块之间不一致）: %d 个" % len(multi))
        for s, v in list(multi.items())[:5]:
            print("   %s -> %s" % (s, sorted(v)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
