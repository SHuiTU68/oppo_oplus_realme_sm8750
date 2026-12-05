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

    /* 1) WebUI-Next sync API: exec(cmd) -> string */
    try {
      const out = ksu.exec(cmd);
      if (typeof out === 'string') {
        finish(out);
        return;
      }
      if (out && typeof out.then === 'function') {
        out.then((v) => finish(v)).catch(() => finish(''));
        return;
      }
    } catch (e) {
      /* fall through to async API */
    }

    /* 2) WebUI-Next async API: exec(cmd, optionsJson, callbackName) */
    const cb = '__memcomp_cb_' + (++seq);
    window[cb] = (code, out) => {
      delete window[cb];
      finish(out);
    };
    const timer = setTimeout(() => {
      delete window[cb];
      finish('');
    }, 5000);

    try {
      ksu.exec(cmd, '{}', cb);
    } catch (e) {
      try {
        ksu.exec(cmd, cb);
      } catch (e2) {
        clearTimeout(timer);
        delete window[cb];
        finish('');
      }
    }
  });
}

function mb(bytes) {
  const n = Number(bytes);
  return Number.isFinite(n) && n > 0 ? (n / 1048576).toFixed(0) + ' MiB' : '-';
}

async function refresh() {
  const codecEl = document.getElementById('codec');
  const szEl = document.getElementById('sz');
  const ratioEl = document.getElementById('ratio');
  const poolEl = document.getElementById('pool');
  const limitEl = document.getElementById('limit');
  const input = document.getElementById('limitin');
  const logEl = document.getElementById('log');

  try {
    if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
      codecEl.textContent = szEl.textContent = ratioEl.textContent = '-';
      poolEl.textContent = limitEl.textContent = '-';
      logEl.textContent = 'ksu.exec 未注入：请用 KernelSU Next / KsuWebUIStandalone 打开本页面';
      return;
    }

    const codec = await sh('cat /sys/kernel/mm/memcomp/compressor');
    const stat = await sh('cat /sys/kernel/mm/memcomp/stat');
    const limit = await sh('cat /sys/kernel/mm/memcomp/limit_mb 2>/dev/null');
    const parts = (stat || '').trim().split(/\s+/);
    const orig = parts[0] || '';
    const comp = parts[1] || '';
    const pool = parts[2] || '';
    const lim = parseInt((limit || '').trim(), 10);
    const ok = !!(codec.trim() && orig);
    codecEl.textContent = ok ? codec.trim() : '-';
    szEl.textContent = ok ? `${orig} / ${comp}` : '-';
    ratioEl.textContent = ok && comp && +comp > 0
      ? `${Math.round(+orig / +comp)}:1` : '-';
    poolEl.textContent = ok && pool
      ? `${mb(pool)} / ${Number.isFinite(lim) && lim > 0 ? lim + ' MiB' : '不限'}`
      : '-';
    limitEl.textContent = Number.isFinite(lim) && lim > 0 ? `${lim} MiB` : (limit ? '不限 (0)' : '内核无此节点');
    if (Number.isFinite(lim)) input.value = String(lim);
    if (!ok) {
      logEl.textContent = '读取失败：ksu.exec 返回空输出。请确认内核支持 /sys/kernel/mm/memcomp/stat，或把管理器 WebUI 控制台报错发我。';
      return;
    }
    const log = await sh('tail -n 20 /data/adb/memcomp/memcomp.log 2>/dev/null');
    logEl.textContent = log || '（暂无日志）';
  } catch (e) {
    codecEl.textContent = szEl.textContent = ratioEl.textContent = '-';
    poolEl.textContent = limitEl.textContent = '-';
    logEl.textContent = 'WebUI JS 错误：' + (e && e.message ? e.message : e);
  }
}

async function saveLimit() {
  const input = document.getElementById('limitin');
  const logEl = document.getElementById('log');
  const v = (input.value || '').trim();
  if (!/^\d+$/.test(v)) {
    logEl.textContent = '池上限必须是大于等于 0 的整数（MiB）；0 表示不限。';
    return;
  }
  const cmd = `v=${v}; echo "$v" > /sys/kernel/mm/memcomp/limit_mb && { sed -i '/^limit_mb=/d' /data/adb/memcomp/config 2>/dev/null; echo "limit_mb=$v" >> /data/adb/memcomp/config; } && echo OK`;
  const out = await sh(cmd);
  if ((out || '').indexOf('OK') >= 0) {
    logEl.textContent = `已保存：limit_mb=${v}（0=不限）。重启后由 post-fs-data/service 继续应用。`;
  } else {
    logEl.textContent = `保存失败：${(out || '').trim() || '内核没有 /sys/kernel/mm/memcomp/limit_mb，或没有写权限。'}`;
  }
  refresh();
}

document.getElementById('refresh').onclick = refresh;
document.getElementById('savelimit').onclick = saveLimit;
document.querySelectorAll('button[data-c]').forEach((b) => {
  b.onclick = async () => {
    const out = await sh(`echo ${b.dataset.c} > /sys/kernel/mm/memcomp/compressor`);
    void out;
    refresh();
  };
});
setTimeout(refresh, 100);
