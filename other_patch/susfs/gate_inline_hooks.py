#!/usr/bin/env python3
"""Gate the upstream SUSFS kernel-side KSU hooks behind CONFIG_KSU_SUSFS_INLINE_HOOK.

The upstream 50_add_susfs patch installs KernelSU entry points (ksu_handle_*)
directly into kernel code under CONFIG_KSU_SUSFS.  When SUSFS features are
combined with a tracepoint hook, those direct calls duplicate the tracepoint
hook, so they must stay disabled.  With the SUSFS inline or a manual hook they
are the actual hook implementation and must stay enabled.

The script only touches #ifdef blocks that reference ksu_* symbols, leaving the
SUSFS feature blocks themselves untouched.
"""

import os
import re
import sys

FILES = [
    "drivers/input/input.c",
    "fs/exec.c",
    "fs/open.c",
    "fs/read_write.c",
    "fs/stat.c",
    "kernel/reboot.c",
    "kernel/sys.c",
]

OPEN_RE = re.compile(r"^\s*#\s*ifdef\s+CONFIG_KSU_SUSFS\b")
NEST_RE = re.compile(r"^\s*#\s*if(?:n?def)?\b")
ENDIF_RE = re.compile(r"^\s*#\s*endif\b")
INLINE_GUARD = "#if defined(CONFIG_KSU_SUSFS) && defined(CONFIG_KSU_SUSFS_INLINE_HOOK)\n"


def gate_file(path):
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        lines = f.readlines()

    out = []
    changed = 0
    i = 0
    while i < len(lines):
        line = lines[i]
        if OPEN_RE.match(line) and "CONFIG_KSU_SUSFS_INLINE_HOOK" not in line:
            depth = 1
            j = i + 1
            body = []
            while j < len(lines):
                cur = lines[j]
                if NEST_RE.match(cur):
                    depth += 1
                elif ENDIF_RE.match(cur):
                    depth -= 1
                if depth == 0:
                    break
                body.append(cur)
                j += 1
            if depth != 0:
                raise SystemExit("unbalanced preprocessor block in %s line %d" % (path, i + 1))
            if any("ksu_" in b for b in body):
                out.append(INLINE_GUARD)
                changed += 1
            else:
                out.append(line)
            out.extend(lines[i + 1 : j + 1])
            i = j + 1
        else:
            out.append(line)
            i += 1

    if changed:
        with open(path, "w", encoding="utf-8") as f:
            f.writelines(out)
    return changed


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: gate_inline_hooks.py <kernel common dir>")
    root = sys.argv[1]
    total = 0
    for rel in FILES:
        path = os.path.join(root, rel)
        if not os.path.exists(path):
            print("skip missing file: %s" % rel)
            continue
        n = gate_file(path)
        print("gated %d block(s) in %s" % (n, rel))
        total += n
    print("total gated blocks: %d" % total)
    if total < 5:
        raise SystemExit("unexpected SUSFS patch layout: only %d KSU hook block(s) found" % total)


if __name__ == "__main__":
    main()
