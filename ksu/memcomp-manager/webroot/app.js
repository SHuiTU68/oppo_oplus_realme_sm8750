let seq = 0;

function sh(cmd) {
  return new Promise((resolve) => {
    let done = false;
    const finish = (v) => {
      if (done) return;
      done = true;
      resolve(typeof v === 'string' ? v : '');
    };

    if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
      finish('');
      return;
    }

    /* 1) WebUI-Next 同步 API：exec(cmd) -> string */
    try {
      const out = ksu.exec(cmd);
      if (typeof out === 'string') { finish(out); return; }
      if (out && typeof out.then === 'function') {
        out.then((v) => finish(v)).catch(() => finish(''));
        return;
      }
    } catch (e) {
      /* fall through */
    }

    /* 2) WebUI-Next 异步 API：exec(cmd, optionsJson, callbackNameString) */
    const cb = '__memcomp_cb_' + (++seq);
    window[cb] = (code, out) => {
      delete window[cb];
      finish(out);
    };
    const timer = setTimeout(() => {
      try { delete window[cb]; } catch (e) {}
      finish('');
    }, 5000);

    try {
      ksu.exec(cmd, '{}', cb);
    } catch (e) {
      try {
        ksu.exec(cmd, cb);
      } catch (e2) {
        clearTimeout(timer);
        try { delete window[cb]; } catch (e3) {}
        finish('');
      }
    }
  });
}

const $ = (id) => document.getElementById(id);

function setText(id, value) {
  const el = $(id);
  if (el) el.textContent = value;
}

function num(v) {
  const n = Number(String(v == null ? '' : v).trim());
  return Number.isFinite(n) ? n : NaN;
}

function fmtBytes(n) {
  if (!Number.isFinite(n) || n < 0) return '-';
  if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' GiB';
  return (n / 1048576).toFixed(1) + ' MiB';
}

function parseSections(out) {
  const map = {};
  let key = '';
  for (const line of String(out || '').split(/\r?\n/)) {
    const m = line.match(/^@@([A-Z0-9]+)@@$/);
    if (m) { key = m[1]; map[key] = ''; continue; }
    if (key) map[key] += line + '\n';
  }
  return map;
}

function parseMeminfo(text) {
  const kv = {};
  for (const m of String(text || '').matchAll(/^([A-Za-z0-9_()]+):\s+(\d+)\s+kB/gm)) {
    kv[m[1]] = Number(m[2]) * 1024;
  }
  return kv;
}

function psiAvg10(text) {
  const m = String(text || '').match(/some\s+avg10=([\d.]+)/);
  return m ? m[1] : '-';
}

const READ_CMD = [
  "printf '@@MEM@@\\n'; cat /proc/meminfo 2>/dev/null",
  "printf '@@PM@@\\n'; cat /proc/pressure/memory 2>/dev/null",
  "printf '@@PC@@\\n'; cat /proc/pressure/cpu 2>/dev/null",
  "printf '@@CODEC@@\\n'; cat /sys/kernel/mm/memcomp/compressor 2>/dev/null",
  "printf '@@STAT@@\\n'; cat /sys/kernel/mm/memcomp/stat 2>/dev/null",
  "printf '@@LIMIT@@\\n'; cat /sys/kernel/mm/memcomp/limit_mb 2>/dev/null",
  "printf '@@SW@@\\n'; cat /proc/sys/vm/swappiness 2>/dev/null",
  "printf '@@WSF@@\\n'; cat /proc/sys/vm/watermark_scale_factor 2>/dev/null",
  "printf '@@PC2@@\\n'; cat /proc/sys/vm/page-cluster 2>/dev/null",
  "printf '@@MGLRU@@\\n'; cat /sys/kernel/mm/lru_gen/enabled 2>/dev/null",
  "printf '@@OSENSE@@\\n'; grep -c 'value=\"true\"' /my_stock/etc/extension/sys_osense_memory_config.xml 2>/dev/null",
  "printf '@@LOG@@\\n'; tail -n 8 /data/adb/memcomp/memcomp.log 2>/dev/null",
].join('; ');

function dashAll() {
  ['pct','avail','mpsi','cpsi','mstate','used','total','actions','released','scans','runtime',
   'codec','orig','comp','pool','eff','limit','mglru','swappiness','wsf','pc','osense'].forEach((id) => setText(id, '-'));
  setText('pct', '--%');
  setText('actions', '--');
  setText('scans', '--');
  setText('runtime', '--');
  $('ring').style.setProperty('--pct', '0%');
}

async function refresh() {
  const hint = $('hint');
  hint.classList.remove('err');

  if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
    dashAll();
    setText('log', 'ksu.exec 未注入：请用 KernelSU Next / KsuWebUIStandalone 打开本页面');
    hint.textContent = 'WebUI 没有拿到 ksu.exec；请确认从模块管理器的 WebUI 打开。';
    hint.classList.add('err');
    return;
  }

  let out = '';
  try {
    out = await sh(READ_CMD);
  } catch (e) {
    out = '';
  }

  if (!String(out || '').trim()) {
    dashAll();
    setText('log', 'ksu.exec 返回空输出。请确认管理器支持同步或回调式 exec，或把 WebUI 控制台报错发我。');
    hint.textContent = '读取失败：内核/管理器没有返回任何输出。';
    hint.classList.add('err');
    return;
  }

  const sec = parseSections(out);
  const mem = parseMeminfo(sec.MEM);
  const total = mem.MemTotal || 0;
  const avail = mem.MemAvailable || 0;
  const used = Math.max(0, total - avail);
  const pct = total > 0 ? Math.min(100, Math.max(0, used / total * 100)) : 0;

  const codec = String(sec.CODEC || '').trim();
  const stat = String(sec.STAT || '').trim().split(/\s+/).filter(Boolean).map(Number);
  const orig = stat[0] || 0;
  const comp = stat[1] || 0;
  const pool = stat[2] || 0;

  const limitRaw = String(sec.LIMIT || '').trim();
  const limit = limitRaw === '' ? NaN : parseInt(limitRaw, 10);
  const memPsi = psiAvg10(sec.PM);
  const cpuPsi = psiAvg10(sec.PC);
  const trueCount = String(sec.OSENSE || '').trim();

  $('ring').style.setProperty('--pct', pct.toFixed(1) + '%');
  setText('pct', pct.toFixed(1) + '%');
  setText('avail', fmtBytes(avail));
  setText('mpsi', `${pct.toFixed(2)}% / ${memPsi}%`);
  setText('cpsi', `${cpuPsi}%`);

  setText('used', fmtBytes(used));
  setText('total', fmtBytes(total));
  setText('actions', '--');
  setText('released', fmtBytes(Math.max(0, orig - pool)));
  setText('scans', '--');
  setText('runtime', '--');
  setText('mstate', codec ? '运行中' : '未启用');

  setText('codec', codec || '--');
  setText('orig', fmtBytes(orig));
  setText('comp', fmtBytes(comp));
  setText('pool', fmtBytes(pool));
  setText('eff', pool > 0 ? `${(orig / pool).toFixed(2)} : 1` : '-');

  setText('limit', limitRaw === '' ? '内核未提供' : (limit === 0 ? '不限 (0)' : `${limit} MiB`));
  setText('mglru', String(sec.MGLRU || '').trim() || '-');
  setText('swappiness', String(sec.SW || '').trim() || '-');
  setText('wsf', String(sec.WSF || '').trim() || '-');
  setText('pc', String(sec.PC2 || '').trim() || '-');
  setText('osense', trueCount === '' ? '-' : `${trueCount} 个${Number(trueCount) === 0 ? '（已关闭）' : '（未全关）'}`);

  if (Number.isFinite(limit)) $('limitin').value = String(limit);
  setText('log', String(sec.LOG || '').trim() || '（暂无日志）');

  if (limitRaw === '') {
    hint.textContent = '当前内核没有 limit_mb 节点；池上限功能需要 688cb5aa 及之后的内核。';
  } else {
    hint.textContent = '0 = 不限；写入后立刻生效，重启后由 post-fs-data/service 继续应用。';
  }

  document.querySelectorAll('button[data-c]').forEach((b) => {
    b.classList.toggle('on', b.dataset.c === codec);
  });
}

async function saveLimit() {
  const input = $('limitin');
  const hint = $('hint');
  const v = String(input.value || '').trim();
  if (!/^\d+$/.test(v)) {
    hint.textContent = '池上限必须是大于等于 0 的整数（MiB）；0 表示不限。';
    hint.classList.add('err');
    return;
  }
  const cmd = `echo ${v} > /sys/kernel/mm/memcomp/limit_mb && { sed -i '/^limit_mb=/d' /data/adb/memcomp/config 2>/dev/null; echo "limit_mb=${v}" >> /data/adb/memcomp/config; } && echo OK`;
  const out = await sh(cmd);
  if (String(out).indexOf('OK') >= 0) {
    hint.classList.remove('err');
    hint.textContent = `已保存 limit_mb=${v}（0=不限）。`;
    await refresh();
  } else {
    hint.classList.add('err');
    hint.textContent = '保存失败：内核没有 limit_mb 节点，或没有写权限。';
  }
}

$('refresh').addEventListener('click', refresh);
$('savelimit').addEventListener('click', saveLimit);
document.querySelectorAll('button[data-c]').forEach((b) => {
  b.addEventListener('click', async () => {
    const out = await sh(`echo ${b.dataset.c} > /sys/kernel/mm/memcomp/compressor`);
    if (!String(out).trim()) {
      $('hint').textContent = `切换 ${b.dataset.c} 失败：没有写权限或内核不支持。`;
      $('hint').classList.add('err');
    }
    await refresh();
  });
});

setTimeout(refresh, 120);
