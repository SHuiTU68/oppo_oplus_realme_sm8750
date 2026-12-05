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

async function refresh() {
  const codecEl = document.getElementById('codec');
  const szEl = document.getElementById('sz');
  const ratioEl = document.getElementById('ratio');
  const logEl = document.getElementById('log');

  try {
    if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
      codecEl.textContent = '-';
      szEl.textContent = '-';
      ratioEl.textContent = '-';
      logEl.textContent = 'ksu.exec 未注入：请用 KernelSU Next / KsuWebUIStandalone 打开本页面';
      return;
    }

    const codec = await sh('cat /sys/kernel/mm/memcomp/compressor');
    const stat = await sh('cat /sys/kernel/mm/memcomp/stat');
    const parts = (stat || '').trim().split(/\s+/);
    const orig = parts[0] || '';
    const comp = parts[1] || '';
    const ok = !!(codec.trim() && orig);
    codecEl.textContent = ok ? codec.trim() : '-';
    szEl.textContent = ok ? `${orig} / ${comp}` : '-';
    ratioEl.textContent = ok && comp && +comp > 0
      ? `${Math.round(+orig / +comp)}:1` : '-';
    if (!ok) {
      logEl.textContent = '读取失败：ksu.exec 返回空输出。请确认内核支持 /sys/kernel/mm/memcomp/stat，或把管理器 WebUI 控制台报错发我。';
      return;
    }
    const log = await sh('tail -n 20 /data/adb/memcomp/memcomp.log 2>/dev/null');
    logEl.textContent = log || '（暂无日志）';
  } catch (e) {
    codecEl.textContent = '-';
    szEl.textContent = '-';
    ratioEl.textContent = '-';
    logEl.textContent = 'WebUI JS 错误：' + (e && e.message ? e.message : e);
  }
}

document.getElementById('refresh').onclick = refresh;
document.querySelectorAll('button[data-c]').forEach((b) => {
  b.onclick = async () => {
    const out = await sh(`echo ${b.dataset.c} > /sys/kernel/mm/memcomp/compressor`);
    void out;
    refresh();
  };
});
setTimeout(refresh, 100);
