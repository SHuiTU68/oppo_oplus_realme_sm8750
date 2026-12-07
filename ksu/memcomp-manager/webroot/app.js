'use strict';

const $ = (id) => document.getElementById(id);
const THEME_KEY = 'memcomp_theme';

let activeView = 'view-home';

function toast(msg) {
  if (typeof ksu !== 'undefined' && ksu.toast) {
    try { ksu.toast(msg); return; } catch (_) {}
  }
  const el = $('toast');
  if (!el) return;
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.remove('show'), 2200);
}

function exec(cmd) {
  return new Promise((resolve) => {
    if (typeof ksu === 'undefined' || !ksu.exec) {
      resolve({ errno: 1, stdout: '', stderr: 'ksu.exec not available' });
      return;
    }
    const key = `_mc_cb_${Date.now()}_${Math.floor(Math.random() * 100000)}`;
    let settled = false;
    const finish = (errno, stdout, stderr) => {
      if (settled) return;
      settled = true;
      try { delete window[key]; } catch (_) {}
      resolve({ errno: Number(errno) || 0, stdout: stdout || '', stderr: stderr || '' });
    };
    window[key] = finish;

    let ret;
    try {
      ret = ksu.exec(cmd, '{}', key);
    } catch (e) {
      try {
        ret = ksu.exec(cmd);
      } catch (e2) {
        finish(1, '', String(e2 && e2.message ? e2.message : e2));
        return;
      }
    }
    if (typeof ret === 'string') {
      finish(0, ret, '');
    } else if (ret && typeof ret.then === 'function') {
      ret.then((v) => finish(0, typeof v === 'string' ? v : JSON.stringify(v), '')).catch((e) => finish(1, '', String(e)));
    }
    setTimeout(() => finish(1, '', 'timeout'), 5000);
  });
}

const READ_CMD = [
  "echo '@@COMP@@'; cat /sys/kernel/mm/memcomp/compressor 2>/dev/null || true",
  "echo '@@STAT@@'; cat /sys/kernel/mm/memcomp/stat 2>/dev/null || true",
  "echo '@@LIMIT@@'; cat /sys/kernel/mm/memcomp/limit_mb 2>/dev/null || true",
  "echo '@@MEMINFO@@'; grep -E 'MemTotal|MemFree|MemAvailable' /proc/meminfo 2>/dev/null || true",
  "echo '@@MEMPSI@@'; head -n 1 /proc/pressure/memory 2>/dev/null || true",
  "echo '@@CPUPSI@@'; head -n 1 /proc/pressure/cpu 2>/dev/null || true",
  "echo '@@SYSCTL@@'; cat /proc/sys/vm/swappiness /proc/sys/vm/watermark_scale_factor /proc/sys/vm/page-cluster 2>/dev/null || true",
  "echo '@@MGLRU@@'; cat /sys/kernel/mm/lru_gen/enabled 2>/dev/null || true",
  "echo '@@PROP@@'; grep -E '^(version|versionCode)=' /data/adb/modules/memcomp_manager/module.prop 2>/dev/null || true",
  "echo '@@OSENSE@@'; grep -c 'value=\"true\"' /my_stock/etc/extension/sys_osense_memory_config.xml 2>/dev/null || true",
  "echo '@@OSENSESIZE@@'; wc -c < /my_stock/etc/extension/sys_osense_memory_config.xml 2>/dev/null || true",
  "echo '@@ZMSCFG@@'; grep -E '^zms_(loop_enable|img_mb)=' /data/adb/memcomp/config 2>/dev/null || true",
  "echo '@@ZMSLOOP@@'; cat /data/adb/memcomp/zms_loop 2>/dev/null || true",
  "echo '@@ZMSBACKEND@@'; cat /sys/kernel/debug/zms/backend 2>/dev/null || true",
  "echo '@@ZMSIMG@@'; stat -c%s /data/adb/memcomp/zms.img 2>/dev/null || true",
  "echo '@@ZMSBDEV@@'; cat /sys/block/zmsb0/dev 2>/dev/null || true",
  "echo '@@ZMSBSIZE@@'; cat /sys/block/zmsb0/size 2>/dev/null || true",
  "echo '@@SWAPS@@'; cat /proc/swaps 2>/dev/null || true",
  "echo '@@KCOMPRESSD@@'; for f in /proc/[0-9]*/task/[0-9]*/comm; do n=$(cat \"$f\" 2>/dev/null); case \"$n\" in kcompressd/*) echo \"$n\" ;; esac; done",
  "echo '@@MODEL@@'; getprop ro.product.model 2>/dev/null || true",
  "echo '@@ANDROID@@'; getprop ro.build.version.release 2>/dev/null || true",
  "echo '@@KERNEL@@'; uname -r 2>/dev/null || true"
].join('\n');

function parseSections(text) {
  const sections = {};
  let cur = null;
  for (const raw of String(text || '').split(/\r?\n/)) {
    const m = raw.match(/^@@([A-Z_]+)@@$/);
    if (m) {
      cur = m[1];
      sections[cur] = '';
    } else if (cur) {
      sections[cur] += raw + '\n';
    }
  }
  for (const k of Object.keys(sections)) sections[k] = sections[k].trim();
  return sections;
}

function fmtBytes(n) {
  n = Number(n) || 0;
  if (n >= 1024 ** 3) return (n / 1024 ** 3).toFixed(2) + ' GiB';
  if (n >= 1024 ** 2) return (n / 1024 ** 2).toFixed(1) + ' MiB';
  if (n >= 1024) return (n / 1024).toFixed(0) + ' KiB';
  return n + ' B';
}

function setText(id, value) {
  const el = $(id);
  if (el) el.textContent = value;
}

function parseProp(prop, key) {
  const line = String(prop || '').split(/\r?\n/).find((l) => l.startsWith(key + '='));
  return line ? line.slice(key.length + 1).trim() : '';
}

async function refresh() {
  const r = await exec(READ_CMD);
  if (!r.stdout) {
    const card = $('status-card');
    if (card) card.classList.add('inactive');
    setText('status-title', '读取失败');
    setText('status-label', r.stderr || '没有拿到 ksu.exec 输出');
    return;
  }
  const s = parseSections(r.stdout);

  const comp = (s.COMP || '').trim() || '未知';
  const stat = (s.STAT || '').trim().split(/\s+/).map(Number).filter((n) => Number.isFinite(n));
  const orig = stat[0] || 0;
  const compressed = stat[1] || 0;
  const pool = stat[2] || 0;
  const limit = (s.LIMIT || '0').trim();

  const mem = {};
  for (const line of (s.MEMINFO || '').split(/\r?\n/)) {
    const m = line.match(/^(\w+):\s+(\d+)\s+kB/);
    if (m) mem[m[1]] = Number(m[2]) * 1024;
  }
  const memTotal = mem.MemTotal || 0;
  const memAvail = mem.MemAvailable || mem.MemFree || 0;

  const mpsi = (s.MEMPSI || '').replace(/^.*?avg10=([0-9.]+).*$/, '$1');
  const cpsi = (s.CPSI || s.CPUPSI || '').replace(/^.*?avg10=([0-9.]+).*$/, '$1');
  const sysvals = (s.SYSCTL || '').split(/\s+/).filter(Boolean);
  const mglru = (s.MGLRU || '—').trim();
  const prop = s.PROP || '';
  const version = parseProp(prop, 'version') || '—';
  const trueCount = Number((s.OSENSE || '').trim());

  const zmsCfg = {};
  for (const line of (s.ZMSCFG || '').split(/\r?\n/)) {
    const m = line.match(/^(zms_[a-z_]+)=(.*)$/);
    if (m) zmsCfg[m[1]] = m[2].trim();
  }
  const zmsOn = zmsCfg.zms_loop_enable === '1';
  const zmsMb = Number(zmsCfg.zms_img_mb) || 2048;
  const zmsLoop = (s.ZMSLOOP || '').trim();
  const zmsBackend = (s.ZMSBACKEND || '').trim();
  const zmsImg = Number(s.ZMSIMG) || 0;
  const kcompList = (s.KCOMPRESSD || '').split(/\s+/).filter(Boolean);
  const zmsbDev = (s.ZMSBDEV || '').trim();
  const zmsbSize = Number(s.ZMSBSIZE) || 0;

  setText('home-comp', comp);
  setText('home-size', `${fmtBytes(orig)} / ${fmtBytes(compressed)}`);
  setText('home-ratio', compressed > 0 ? (orig / compressed).toFixed(2) + ' : 1' : '—');
  setText('home-pool', `${fmtBytes(pool)}${memTotal ? ' · ' + ((pool / memTotal) * 100).toFixed(1) + '% RAM' : ''}`);
  setText('home-limit', limit === '0' ? '不限' : `${limit} MiB`);
  setText('home-model', (s.MODEL || '—').trim());
  setText('home-android', `Android ${(s.ANDROID || '—').trim()}`);
  setText('home-kernel', (s.KERNEL || '—').trim());
  setText('home-version', version);
  setText('dash-comp', fmtBytes(compressed));
  setText('dash-save', fmtBytes(Math.max(0, orig - compressed)));
  setText('dash-limit', Number(limit) > 0 ? `${limit} MiB` : '不限');
  setText('dash-zms', zmsOn ? 'ON' : 'OFF');
  const limitBytes = Number(limit) > 0 ? Number(limit) * 1024 * 1024 : 0;
  const pct = limitBytes > 0 ? Math.min(100, (pool / limitBytes) * 100)
    : (memTotal > 0 ? Math.min(100, (pool / memTotal) * 100) : 0);
  const fill = $('dash-fill');
  if (fill) fill.style.width = pct.toFixed(1) + '%';
  setText('dash-pool-foot', `池 ${fmtBytes(pool)} · ${pct.toFixed(1)}%`);
  setText('dash-limit-foot', limitBytes > 0 ? `上限 ${fmtBytes(limitBytes)}` : `RAM ${fmtBytes(memTotal)}`);
  const ratioVal = compressed > 0 ? orig / compressed : 0;
  setGauge('gauge-ratio', Math.min(100, ratioVal / 4 * 100), ratioVal > 0 ? ratioVal.toFixed(2) + '×' : '—', 'gauge-ratio-foot', `${fmtBytes(orig)} / ${fmtBytes(compressed)}`);
  setGauge('gauge-pool', pct, pct.toFixed(0) + '%', 'gauge-pool-foot', `${fmtBytes(pool)} / ${limitBytes > 0 ? fmtBytes(limitBytes) : fmtBytes(memTotal)}`);
  const swapLines = (s.SWAPS || '').trim().split(/\r?\n/).filter((l) => l.includes('/dev/'));
  const zmsbLine = swapLines.find((l) => l.includes('zmsb'));
  const swapParts = swapLines[0] ? swapLines[0].trim().split(/\s+/) : [];
  const swapSize = Number(swapParts[2]) || 0;
  const swapUsed = Number(swapParts[3]) || 0;
  const swapPct = swapSize > 0 ? (swapUsed / swapSize) * 100 : 0;
  setGauge('gauge-swap', Math.min(100, swapPct), swapSize > 0 ? (swapPct).toFixed(0) + '%' : '—', 'gauge-swap-foot', swapSize > 0 ? `${fmtBytes(swapUsed * 1024)} / ${fmtBytes(swapSize * 1024)}` : '未启用');

  setText('home-zms', zmsbLine ? `ZMSB ${fmtBytes(zmsbSize * 512)}` : (zmsbDev ? 'ZMSB 已创建，未 swapon' : '未启用'));
  if (zmsbLine) setText('dash-zms', 'ON');
  setText('home-kcomp', kcompList.length ? kcompList.join(' / ') : '未检测到');

  setText('zms-state', zmsbLine
    ? `ZMSB 已启用 · ${fmtBytes(zmsbSize * 512)} · ${(s.SWAPS || '').split(/\r?\n/).find((l) => l.includes('zmsb')) || ''}`
    : (zmsbDev ? 'ZMSB 设备已创建，未 swapon' : '未启用（需要 zmsb25+ 内核）'));
  setText('zms-chip', zmsbLine ? 'ON' : 'OFF');
  const zmsBtn = $('zms-toggle');
  if (zmsBtn) zmsBtn.textContent = zmsOn ? '关闭 loop' : '开启 loop';
  if (document.activeElement !== $('zms-mb-input')) {
    const zi = $('zms-mb-input');
    if (zi) zi.value = zmsMb;
  }

  setText('tune-current', comp);
  setText('tune-chip', comp.toUpperCase());
  setText('tune-swappiness', sysvals[0] || '—');
  setText('tune-wsf', sysvals[1] || '—');
  setText('tune-pc', sysvals[2] || '—');
  setText('tune-mglru', mglru);
  setText('opt-version', version);
  setText('opt-osense', trueCount === 7 ? '已注入（3 项关闭）' : trueCount === 10 ? '未注入（原厂 10 项 true）' : `true 数量：${Number.isFinite(trueCount) ? trueCount : '—'}`);

  const card = $('status-card');
  if (card) card.classList.toggle('inactive', !comp || comp === '未知');
  setText('status-title', comp && comp !== '未知' ? '运行中' : '未就绪');
  setText('mode-badge', comp && comp !== '未知' ? comp.toUpperCase() : '');
  setText('status-label', `Memavailable ${fmtBytes(memAvail)} / ${fmtBytes(memTotal)} · 内存 PSI ${mpsi && mpsi !== s.MEMPSI ? mpsi : '—'} · CPU PSI ${cpsi && cpsi !== (s.CPSI || s.CPUPSI) ? cpsi : '—'}`);

  if (document.activeElement !== $('limit-input')) {
    const input = $('limit-input');
    if (input) input.value = limit;
  }
}

async function setCompressor(name) {
  const r = await exec(`echo ${name} > /sys/kernel/mm/memcomp/compressor 2>&1`);
  if (r.errno !== 0 || (r.stderr && r.stderr.trim())) {
    toast(`切换失败：${(r.stderr || r.stdout || '未知错误').trim()}`);
  } else {
    toast(`已切到 ${name}`);
  }
  await refresh();
}

async function saveLimit() {
  const input = $('limit-input');
  const n = Number(input ? input.value : NaN);
  if (!Number.isInteger(n) || n < 0 || n > 1048576) {
    toast('请输入 0–1048576 的整数 MiB');
    return;
  }
  const cmd = [
    `echo ${n} > /sys/kernel/mm/memcomp/limit_mb`,
    `sed -i '/^limit_mb=/d' /data/adb/memcomp/config 2>/dev/null || true`,
    `echo limit_mb=${n} >> /data/adb/memcomp/config`
  ].join('; ');
  const r = await exec(cmd);
  if (r.errno !== 0 || (r.stderr && r.stderr.trim())) {
    toast(`保存失败：${(r.stderr || r.stdout || '未知错误').trim()}`);
  } else {
    toast(`池上限已设为 ${n === 0 ? '不限' : n + ' MiB'}`);
  }
  await refresh();
}

async function saveZms(enable, mb) {
  const n = Number(mb);
  if (!Number.isInteger(n) || n < 128 || n > 65536) {
    toast('镜像大小请输入 128–65536 的整数 MiB');
    return;
  }
  const cmd = [
    "sed -i '/^zms_loop_enable=/d;/^zms_img_mb=/d' /data/adb/memcomp/config 2>/dev/null || true",
    `echo zms_loop_enable=${enable ? 1 : 0} >> /data/adb/memcomp/config`,
    `echo zms_img_mb=${n} >> /data/adb/memcomp/config`
  ].join('; ');
  const r = await exec(cmd);
  if (r.errno !== 0 || (r.stderr && r.stderr.trim())) {
    toast(`保存失败：${(r.stderr || r.stdout || '未知错误').trim()}`);
  } else {
    toast(enable ? '已开启 ZMS loop，重启后生效' : '已关闭 ZMS loop，重启后生效');
  }
  await refresh();
}

async function loadLogs() {
  const pre = $('log');
  if (pre) pre.textContent = '读取中…';
  const r = await exec('tail -n 160 /data/adb/memcomp/memcomp.log 2>/dev/null || true');
  if (pre) {
    const text = (r.stdout || '').trim();
    pre.textContent = text || '还没有日志。等模块 service 跑过一轮后再来。';
  }
}

const VIEW_TITLES = {
  'view-home': 'Memcomp',
  'view-dashboard': '仪表盘',
  'view-tune': '压缩设置',
  'view-logs': '日志',
  'view-options': '设置'
};

function setGauge(id, pct, value, footId, foot) {
  const el = $(id);
  if (el) el.style.setProperty('--p', Math.max(0, Math.min(100, pct || 0)).toFixed(1));
  if (value != null) setText(id + '-val', value);
  if (footId) setText(footId, foot);
}

function showView(id) {
  if (!VIEW_TITLES[id]) return;
  activeView = id;
  document.querySelectorAll('.view-content').forEach((v) => v.classList.toggle('active', v.id === id));
  document.querySelectorAll('.nav-item').forEach((n) => n.classList.toggle('active', n.dataset.target === id));
  const title = $('top-app-bar-title');
  if (title) title.textContent = VIEW_TITLES[id];
  const page = $('page-container');
  if (page) page.scrollTop = 0;
  if (id === 'view-logs') loadLogs();
  if (id === 'view-home' || id === 'view-dashboard' || id === 'view-tune' || id === 'view-options') refresh();
}

function applyTheme(theme) {
  const t = ['system', 'light', 'dark'].includes(theme) ? theme : 'system';
  document.documentElement.dataset.theme = t;
  try { localStorage.setItem(THEME_KEY, t); } catch (_) {}
  document.querySelectorAll('[data-theme-choice]').forEach((row) => row.classList.toggle('selected', row.dataset.themeChoice === t));
  document.querySelectorAll('[data-theme-dot]').forEach((dot) => dot.classList.toggle('selected', dot.dataset.themeDot === t));
}

function init() {
  let saved = 'system';
  try { saved = localStorage.getItem(THEME_KEY) || 'system'; } catch (_) {}
  applyTheme(saved);

  document.querySelectorAll('.nav-item').forEach((item) => {
    item.addEventListener('click', () => showView(item.dataset.target));
  });

  document.querySelectorAll('[data-comp]').forEach((btn) => {
    btn.addEventListener('click', () => setCompressor(btn.dataset.comp));
  });

  const save = $('save-limit');
  if (save) save.addEventListener('click', saveLimit);
  const zmsBtn = $('zms-toggle');
  if (zmsBtn) zmsBtn.addEventListener('click', () => {
    const on = $('zms-chip') && $('zms-chip').textContent === 'ON';
    const mb = $('zms-mb-input') ? $('zms-mb-input').value : 2048;
    saveZms(!on, mb);
  });
  const zmsSave = $('save-zms');
  if (zmsSave) zmsSave.addEventListener('click', () => {
    const on = $('zms-chip') && $('zms-chip').textContent === 'ON';
    const mb = $('zms-mb-input') ? $('zms-mb-input').value : 2048;
    saveZms(on, mb);
  });
  const refreshBtn = $('refresh-log');
  if (refreshBtn) refreshBtn.addEventListener('click', loadLogs);
  const refreshOpt = $('refresh-options');
  if (refreshOpt) refreshOpt.addEventListener('click', refresh);

  document.querySelectorAll('[data-theme-choice]').forEach((row) => {
    row.addEventListener('click', () => applyTheme(row.dataset.themeChoice));
  });

  const page = $('page-container');
  const top = $('top-app-bar');
  if (page && top) {
    page.addEventListener('scroll', () => {
      top.classList.toggle('show-title', page.scrollTop > 8);
    }, { passive: true });
  }

  document.body.classList.remove('loading');
  refresh();
}

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', init);
} else {
  init();
}
