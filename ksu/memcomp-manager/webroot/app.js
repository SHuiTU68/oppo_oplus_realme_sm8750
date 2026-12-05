const sh = (cmd) => new Promise((res) => {
  if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
    res('');
    return;
  }
  let done = false;
  const finish = (v) => {
    if (done) return;
    done = true;
    res(typeof v === 'string' ? v : '');
  };
  const timer = setTimeout(() => finish(''), 5000);
  try {
    let ret;
    try {
      ret = ksu.exec(cmd, '{}', (errno, stdout) => {
        clearTimeout(timer);
        finish(stdout);
      });
    } catch (e) {
      ret = ksu.exec(cmd);
    }
    if (typeof ret === 'string') {
      clearTimeout(timer);
      finish(ret);
    } else if (ret && typeof ret.then === 'function') {
      ret.then((v) => { clearTimeout(timer); finish(v); })
         .catch(() => { clearTimeout(timer); finish(''); });
    }
  } catch (e) {
    clearTimeout(timer);
    finish('');
  }
});
async function refresh() {
  const codec = await sh('cat /sys/kernel/mm/memcomp/compressor');
  const stat = await sh('cat /sys/kernel/mm/memcomp/stat');
  const [orig, comp] = stat.trim().split(/\s+/);
  const ok = !!(codec.trim() && orig);
  document.getElementById('codec').textContent = ok ? codec.trim() : '-';
  document.getElementById('sz').textContent = ok ? `${orig} / ${comp}` : '-';
  document.getElementById('ratio').textContent =
    ok && comp && +comp > 0 ? `${Math.round(+orig / +comp)}:1` : '-';
  document.getElementById('log').textContent = ok
    ? await sh('tail -n 20 /data/adb/memcomp/memcomp.log 2>/dev/null')
    : '读取失败：WebUI 没有拿到 ksu.exec 输出（兼容同步/异步 API；请确认管理器支持 WebUI）';
}
document.getElementById('refresh').onclick = refresh;
document.querySelectorAll('button[data-c]').forEach((b) => {
  b.onclick = async () => {
    await sh(`echo ${b.dataset.c} > /sys/kernel/mm/memcomp/compressor`);
    refresh();
  };
});
setTimeout(refresh, 100);
