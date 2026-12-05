const sh = (cmd) => new Promise((res) => {
  if (typeof ksu !== 'undefined') ksu.exec(cmd, '{}', (e, o) => res(o || ''));
  else res('');
});
async function refresh() {
  const codec = await sh('cat /sys/kernel/mm/memcomp/compressor');
  const stat = await sh('cat /sys/kernel/mm/memcomp/stat');
  const [orig, comp] = stat.trim().split(/\s+/);
  document.getElementById('codec').textContent = codec.trim() || '-';
  document.getElementById('sz').textContent = orig ? `${orig} / ${comp}` : '-';
  document.getElementById('ratio').textContent =
    comp && +comp > 0 ? `${Math.round(+orig / +comp)}:1` : '-';
  document.getElementById('log').textContent =
    await sh('tail -n 20 /data/adb/memcomp/memcomp.log 2>/dev/null');
}
document.getElementById('refresh').onclick = refresh;
document.querySelectorAll('button[data-c]').forEach((b) => {
  b.onclick = async () => {
    await sh(`echo ${b.dataset.c} > /sys/kernel/mm/memcomp/compressor`);
    refresh();
  };
});
refresh();
