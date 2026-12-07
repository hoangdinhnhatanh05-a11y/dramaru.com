// Tab Dashboard (tiếng Việt) cho trang quản trị /admin/:
// - Tổng quan KPI (thời lượng xem, người xem, lượt phát, người dùng, doanh thu, P95 latency)
// - Báo cáo hiệu quả bộ phim & drill-down từng tập (kèm phễu giữ chân, xuất CSV)
// - Performance & latency hệ thống (Live Probe qua admin-health, histogram P50/P95/P99,
//   PostgreSQL stats, pg_stat_statements, độ trễ hàng đợi push/email)
// - Người dùng, doanh thu T-Kassa / IAP / xu & cảnh báo vận hành.
//
// An toàn: mọi dữ liệu từ server chỉ đi qua textContent (h()/fill()/svgEl()), không innerHTML;
// mọi RPC admin_dashboard_* và Edge Function admin-health đều kiểm tra is_admin() (MFA aal2).

import { $, h, fill, show, hide, rpc, callFunction, formatRub } from './core.js';
import { perfNow } from './telemetry.js';

const SVG_NS = 'http://www.w3.org/2000/svg';
const DRAMAS_PAGE_SIZE = 25;
const AUTO_REFRESH_MS = 60000;

const intFmt = new Intl.NumberFormat('vi-VN', { maximumFractionDigits: 0 });
const dec1Fmt = new Intl.NumberFormat('vi-VN', { minimumFractionDigits: 0, maximumFractionDigits: 1 });
const dec2Fmt = new Intl.NumberFormat('vi-VN', { minimumFractionDigits: 0, maximumFractionDigits: 2 });

const SOURCE_META = {
  edge: { label: 'Edge Functions', cls: 'src-edge' },
  web_rpc: { label: 'Web RPC', cls: 'src-rpc' },
  web_video: { label: 'Video Player', cls: 'src-video' },
  probe: { label: 'Live Probe', cls: 'src-probe' },
};

const TREND_METRICS = {
  watch_seconds: { label: 'Thời lượng xem', color: 'accent', format: (v) => formatWatchTime(v), short: (v) => formatWatchShort(v) },
  plays: { label: 'Lượt phát', color: 'gold', format: (v) => `${fmtInt(v)} lượt`, short: (v) => fmtCompact(v) },
  viewers: { label: 'Người xem-ngày', color: 'ok', format: (v) => `${fmtInt(v)} lượt xem/ngày`, short: (v) => fmtCompact(v) },
  paid_kopecks: { label: 'Doanh thu T-Kassa', color: 'gold', format: (v) => formatRub(v), short: (v) => `${fmtCompact(Math.round(v / 100))}₽` },
  new_users: { label: 'Tài khoản đăng ký mới', color: 'ok', format: (v) => `${fmtInt(v)} tài khoản`, short: (v) => fmtCompact(v) },
  unlocks: { label: 'Lượt mở khoá tập', color: 'accent', format: (v) => `${fmtInt(v)} tập`, short: (v) => fmtCompact(v) },
};

// ------------------------------------------------------------------ formatting helpers

export const fmtInt = (n) => intFmt.format(Math.round(Number(n) || 0));

export function fmtCompact(n) {
  const v = Number(n) || 0;
  if (Math.abs(v) >= 1_000_000) return `${dec1Fmt.format(v / 1_000_000)}M`;
  if (Math.abs(v) >= 1_000) return `${dec1Fmt.format(v / 1_000)}k`;
  return fmtInt(v);
}

export function formatWatchTime(seconds) {
  const total = Math.max(0, Math.round(Number(seconds) || 0));
  if (total === 0) return '0 giây';
  if (total < 60) return `${total} giây`;
  const hours = Math.floor(total / 3600);
  const mins = Math.floor((total % 3600) / 60);
  const secs = total % 60;
  if (hours === 0) return secs ? `${mins} phút ${secs} giây` : `${mins} phút`;
  if (hours >= 100) return `${fmtInt(hours)} giờ${mins ? ` ${mins} phút` : ''}`;
  return mins ? `${hours} giờ ${mins} phút` : `${hours} giờ`;
}

export function formatWatchShort(seconds) {
  const total = Math.max(0, Number(seconds) || 0);
  if (total >= 3600) return `${dec1Fmt.format(total / 3600)}h`;
  if (total >= 60) return `${Math.round(total / 60)}p`;
  return `${Math.round(total)}s`;
}

export function formatClock(seconds) {
  const s = Math.max(0, Math.round(Number(seconds) || 0));
  if (!s) return '—';
  const hPart = Math.floor(s / 3600);
  const mPart = Math.floor((s % 3600) / 60);
  const sPart = s % 60;
  if (hPart > 0) return `${hPart}:${String(mPart).padStart(2, '0')}:${String(sPart).padStart(2, '0')}`;
  return `${mPart}:${String(sPart).padStart(2, '0')}`;
}

export function formatMs(ms) {
  if (ms == null || Number.isNaN(Number(ms))) return '—';
  const v = Number(ms);
  if (v >= 1000) return `${dec2Fmt.format(v / 1000)} s`;
  return v < 10 && v > 0 ? `${dec1Fmt.format(v)} ms` : `${Math.round(v)} ms`;
}

export function formatSec(sec) {
  if (sec == null || Number.isNaN(Number(sec))) return '—';
  const v = Number(sec);
  if (v < 60) return `${dec1Fmt.format(v)} s`;
  if (v < 3600) return `${Math.floor(v / 60)}p ${Math.round(v % 60)}s`;
  return `${dec1Fmt.format(v / 3600)} giờ`;
}

export function formatBytes(bytes) {
  const b = Math.max(0, Number(bytes) || 0);
  if (b >= 1024 ** 3) return `${dec2Fmt.format(b / 1024 ** 3)} GB`;
  if (b >= 1024 ** 2) return `${dec1Fmt.format(b / 1024 ** 2)} MB`;
  if (b >= 1024) return `${dec1Fmt.format(b / 1024)} KB`;
  return `${fmtInt(b)} B`;
}

export function formatUptime(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0));
  const days = Math.floor(s / 86400);
  const hours = Math.floor((s % 86400) / 3600);
  const mins = Math.floor((s % 3600) / 60);
  if (days > 0) return `${days} ngày ${hours} giờ`;
  if (hours > 0) return `${hours} giờ ${mins} phút`;
  return `${mins} phút`;
}

export function formatPct(val) {
  if (val == null || Number.isNaN(Number(val))) return '—';
  return `${dec1Fmt.format(Number(val))}%`;
}

export function formatAge(iso) {
  if (!iso || iso === '-infinity') return 'Chưa chạy';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return 'Chưa chạy';
  const diff = Math.max(0, Math.floor((Date.now() - d.getTime()) / 1000));
  if (diff < 60) return 'Vừa xong';
  if (diff < 3600) return `${Math.floor(diff / 60)} phút trước`;
  if (diff < 86400) return `${Math.floor(diff / 3600)} giờ trước`;
  return `${Math.floor(diff / 86400)} ngày trước`;
}

export function shortDay(isoDay) {
  const [, m, d] = String(isoDay ?? '').split('-');
  return d && m ? `${d}/${m}` : String(isoDay ?? '');
}

export function shortBucket(iso, stepHours) {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  if (stepHours >= 24) return `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}`;
  return `${String(d.getHours()).padStart(2, '0')}:00`;
}

export function computeDelta(current, previous) {
  const cur = Number(current) || 0;
  const prev = Number(previous) || 0;
  if (prev === 0 && cur === 0) return { text: '0% so với kỳ trước', cls: 'flat' };
  if (prev === 0) return { text: 'Mới trong kỳ này', cls: 'up' };
  const pct = ((cur - prev) / prev) * 100;
  const sign = pct > 0 ? '+' : '';
  return {
    text: `${sign}${dec1Fmt.format(pct)}% so với kỳ trước`,
    cls: pct > 0.5 ? 'up' : pct < -0.5 ? 'down' : 'flat',
  };
}

// Guard against CSV formula injection (CWE-1236) and escape quotes for Excel/Sheets.
export function csvCell(value) {
  let s = value == null ? '' : String(value);
  if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return `"${s.replaceAll('"', '""')}"`;
}

function downloadCsv(filename, headers, rows) {
  if (typeof globalThis.Blob !== 'function' || typeof globalThis.URL?.createObjectURL !== 'function') return;
  const lines = [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))];
  const blob = new Blob([`\uFEFF${lines.join('\r\n')}`], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: filename });
  document.body.append(a);
  a.click();
  a.remove();
  if (typeof globalThis.setTimeout === 'function') {
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
}

function errorText(error) {
  const code = error?.code ?? error?.message;
  return ({
    FORBIDDEN: 'Không có quyền truy cập: tài khoản không phải quản trị viên hoặc chưa xác thực 2 bước (MFA).',
    MFA_REQUIRED: 'Cần xác thực mã 6 số từ ứng dụng (2FA). Vui lòng tải lại trang.',
    NOT_AUTHENTICATED: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
    DRAMA_NOT_FOUND: 'Không tìm thấy bộ phim này.',
    BAD_SORT: 'Tiêu chí sắp xếp không hợp lệ.',
    BAD_STATUS: 'Bộ lọc trạng thái không hợp lệ.',
  })[code] ?? (code ? `Lỗi tải dữ liệu dashboard (${code}). Hãy kiểm tra migration 20261207000100.` : 'Không thể kết nối máy chủ.');
}

// ------------------------------------------------------------------ safe SVG primitives

function svgEl(tag, attrs = {}, ...children) {
  const node = document.createElementNS(SVG_NS, tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value === false || value == null) continue;
    node.setAttribute(key, String(value));
  }
  for (const child of children.flat()) {
    if (child == null || child === false) continue;
    node.append(child instanceof Node ? child : document.createTextNode(String(child)));
  }
  return node;
}

function renderBarChart(container, items, {
  height = 220,
  valueOf,
  labelOf,
  tooltipOf,
  formatY,
  colorClassOf = () => 'accent',
  emptyText = 'Chưa có dữ liệu trong khoảng thời gian này.',
  maxValue = null,
}) {
  if (!items?.length) {
    fill(container, h('p', { class: 'dash-empty muted small' }, emptyText));
    return;
  }
  const vals = items.map((item) => Math.max(0, Number(valueOf(item)) || 0));
  const peak = maxValue != null ? maxValue : Math.max(...vals);
  if (peak <= 0) {
    fill(container, h('p', { class: 'dash-empty muted small' }, emptyText));
    return;
  }

  const W = 760;
  const H = height;
  const padL = 54;
  const padR = 14;
  const padT = 14;
  const padB = 30;
  const plotW = W - padL - padR;
  const plotH = H - padT - padB;
  const nodes = [];

  for (let i = 0; i <= 4; i++) {
    const ratio = i / 4;
    const y = padT + plotH * (1 - ratio);
    nodes.push(svgEl('line', { x1: padL, y1: y.toFixed(1), x2: W - padR, y2: y.toFixed(1), class: 'dash-gridline' }));
    nodes.push(svgEl('text', { x: padL - 8, y: (y + 4).toFixed(1), 'text-anchor': 'end', class: 'dash-axis' }, formatY(peak * ratio)));
  }

  const slot = plotW / items.length;
  const barW = Math.max(2, Math.min(28, slot * 0.68));
  const labelEvery = Math.max(1, Math.ceil(items.length / 8));

  items.forEach((item, idx) => {
    const val = vals[idx];
    const barH = val > 0 ? Math.max(2, (val / peak) * plotH) : 0;
    const x = padL + idx * slot + (slot - barW) / 2;
    const y = padT + plotH - barH;
    const cls = colorClassOf(item, idx);
    const rect = svgEl('rect', {
      x: x.toFixed(1),
      y: y.toFixed(1),
      width: barW.toFixed(1),
      height: barH.toFixed(1),
      rx: Math.min(3, barW / 2).toFixed(1),
      class: `dash-bar dash-bar-${cls}`,
    }, svgEl('title', {}, tooltipOf(item, val)));
    nodes.push(rect);

    const minGapToLast = labelEvery <= 1 ? 1 : Math.max(2, Math.ceil(labelEvery * 0.65));
    const showLabel = idx === items.length - 1 || (idx % labelEvery === 0 && (items.length - 1 - idx) >= minGapToLast);
    if (showLabel) {
      nodes.push(svgEl('text', {
        x: (padL + idx * slot + slot / 2).toFixed(1),
        y: H - 8,
        'text-anchor': 'middle',
        class: 'dash-axis',
      }, labelOf(item, idx)));
    }
  });

  fill(container, svgEl('svg', { viewBox: `0 0 ${W} ${H}`, class: 'dash-svg', role: 'img', 'aria-label': 'Biểu đồ cột' }, nodes));
}

function renderLatencyChart(container, series, { sourceFilter = 'all', stepHours = 1 }) {
  if (!series?.length) {
    fill(container, h('p', { class: 'dash-empty muted small' }, 'Chưa có mẫu latency nào. Bấm «Chạy kiểm tra live» hoặc mở một trang web để bắt đầu ghi nhận.'));
    return;
  }

  const lines = sourceFilter === 'all'
    ? [
      { key: 'p95_ms', label: 'P95 tổng', cls: 'accent' },
      { key: 'p50_ms', label: 'P50 tổng', cls: 'ok' },
    ]
    : [{
      key: ({ edge: 'edge_p95_ms', web_rpc: 'rpc_p95_ms', web_video: 'video_p95_ms', probe: 'probe_p95_ms' })[sourceFilter],
      label: `P95 ${SOURCE_META[sourceFilter]?.label ?? sourceFilter}`,
      cls: 'gold',
    }];

  const allValues = [];
  for (const row of series) {
    for (const ln of lines) {
      const v = row[ln.key];
      if (v != null && Number.isFinite(Number(v))) allValues.push(Number(v));
    }
  }
  if (!allValues.length) {
    fill(container, h('p', { class: 'dash-empty muted small' }, 'Chưa có mẫu latency cho nguồn này trong cửa sổ đã chọn.'));
    return;
  }

  const peak = Math.max(50, Math.max(...allValues) * 1.12);
  const W = 760;
  const H = 220;
  const padL = 56;
  const padR = 16;
  const padT = 16;
  const padB = 30;
  const plotW = W - padL - padR;
  const plotH = H - padT - padB;
  const nodes = [];

  for (let i = 0; i <= 4; i++) {
    const ratio = i / 4;
    const y = padT + plotH * (1 - ratio);
    nodes.push(svgEl('line', { x1: padL, y1: y.toFixed(1), x2: W - padR, y2: y.toFixed(1), class: 'dash-gridline' }));
    nodes.push(svgEl('text', { x: padL - 8, y: (y + 4).toFixed(1), 'text-anchor': 'end', class: 'dash-axis' }, formatMs(peak * ratio)));
  }

  const xOf = (idx) => (series.length === 1 ? padL + plotW / 2 : padL + (idx / (series.length - 1)) * plotW);
  const yOf = (val) => padT + plotH * (1 - Math.max(0, val) / peak);
  const labelEvery = Math.max(1, Math.ceil(series.length / 8));

  series.forEach((row, idx) => {
    if (row.error_count > 0) {
      const x = xOf(idx);
      nodes.push(svgEl('line', {
        x1: x.toFixed(1), y1: padT + plotH, x2: x.toFixed(1), y2: padT + plotH - Math.min(28, 6 + row.error_count * 4),
        class: 'dash-err-tick',
      }, svgEl('title', {}, `${shortBucket(row.bucket, stepHours)}: ${row.error_count} lỗi / ${row.total_count} mẫu`)));
    }
    const minGapToLast = labelEvery <= 1 ? 1 : Math.max(2, Math.ceil(labelEvery * 0.65));
    if (idx === series.length - 1 || (idx % labelEvery === 0 && (series.length - 1 - idx) >= minGapToLast)) {
      nodes.push(svgEl('text', { x: xOf(idx).toFixed(1), y: H - 8, 'text-anchor': 'middle', class: 'dash-axis' }, shortBucket(row.bucket, stepHours)));
    }
  });

  for (const ln of lines) {
    let path = '';
    series.forEach((row, idx) => {
      const raw = row[ln.key];
      if (raw == null) return;
      const val = Number(raw);
      const x = xOf(idx).toFixed(1);
      const y = yOf(val).toFixed(1);
      path += path === '' || series[idx - 1]?.[ln.key] == null ? `M${x},${y}` : ` L${x},${y}`;
    });
    if (path) {
      nodes.push(svgEl('path', { d: path, fill: 'none', class: `dash-line dash-line-${ln.cls}` }));
    }
    series.forEach((row, idx) => {
      const raw = row[ln.key];
      if (raw == null) return;
      const val = Number(raw);
      nodes.push(svgEl('circle', {
        cx: xOf(idx).toFixed(1),
        cy: yOf(val).toFixed(1),
        r: series.length > 36 ? 2.5 : 3.5,
        class: `dash-dot dash-dot-${ln.cls}`,
      }, svgEl('title', {}, `${shortBucket(row.bucket, stepHours)} · ${ln.label}: ${formatMs(val)} (${row.total_count} mẫu, ${row.error_count} lỗi)`)));
    });
  }

  const legend = h('div', { class: 'dash-legend small muted' },
    ...lines.map((ln) => h('span', { class: 'dash-legend-item' }, h('i', { class: `dash-swatch dash-swatch-${ln.cls}` }), ln.label)),
    h('span', { class: 'dash-legend-item' }, h('i', { class: 'dash-swatch dash-swatch-danger' }), 'Vạch lỗi'),
  );
  fill(container, [
    legend,
    svgEl('svg', { viewBox: `0 0 ${W} ${H}`, class: 'dash-svg', role: 'img', 'aria-label': 'Biểu đồ độ trễ' }, nodes),
  ]);
}

function progressBar(pct, tone = 'accent') {
  const clamped = Math.max(0, Math.min(100, Number(pct) || 0));
  const inner = h('span', { class: `dash-meter-fill dash-meter-${tone}` });
  inner.style.width = `${clamped}%`;
  return h('span', { class: 'dash-meter' }, inner);
}

// ------------------------------------------------------------------ state

const state = {
  active: false,
  subtab: 'overview',
  periodDays: 30,
  sysHours: 24,
  trendMetric: 'watch_seconds',
  latSourceFilter: 'all',
  dramaSearch: '',
  dramaStatus: 'all',
  dramaSort: 'watch_seconds',
  dramaDir: 'desc',
  dramaOffset: 0,
  selectedDramaId: null,
  overview: null,
  dramasPage: null,
  episodesData: null,
  system: null,
  probe: null,
  probeRanOnce: false,
  onNavigateTab: () => {},
};

let overviewReq = 0;
let dramasReq = 0;
let episodesReq = 0;
let systemReq = 0;
let probeReq = 0;
let searchTimer = null;
let autoTimer = null;

function setError(error = null) {
  const box = $('#dash-error');
  if (!box) return;
  if (error) show(box, errorText(error));
  else hide(box);
}

function stampUpdated() {
  const el = $('#dash-updated');
  if (!el) return;
  const now = new Date();
  el.textContent = `Cập nhật lúc ${now.toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit', second: '2-digit' })} · Kỳ ${state.periodDays} ngày · Cửa sổ latency ${state.sysHours >= 48 ? `${Math.round(state.sysHours / 24)} ngày` : `${state.sysHours} giờ`}`;
}

function syncAutoRefresh() {
  if (autoTimer != null && typeof globalThis.clearInterval === 'function') {
    clearInterval(autoTimer);
    autoTimer = null;
  }
  const checked = Boolean($('#dash-autorefresh')?.checked);
  if (state.active && checked && typeof globalThis.setInterval === 'function') {
    autoTimer = setInterval(() => {
      if (!globalThis.document?.hidden && state.active) loadDashboard({ silent: true });
    }, AUTO_REFRESH_MS);
  }
}

// ------------------------------------------------------------------ loaders

async function fetchOverview() {
  const req = ++overviewReq;
  const data = await rpc('admin_dashboard_overview', { p_days: state.periodDays });
  if (req !== overviewReq) return;
  state.overview = data;
  renderOverview();
  renderBusiness();
}

async function fetchDramas() {
  const req = ++dramasReq;
  const data = await rpc('admin_dashboard_dramas', {
    p_days: state.periodDays,
    p_sort: state.dramaSort,
    p_dir: state.dramaDir,
    p_search: state.dramaSearch,
    p_status: state.dramaStatus,
    p_limit: DRAMAS_PAGE_SIZE,
    p_offset: state.dramaOffset,
  });
  if (req !== dramasReq) return;
  state.dramasPage = data;
  renderDramasTable();
  if (state.dramaOffset === 0 && !state.dramaSearch && state.dramaStatus === 'all' && state.dramaSort === 'watch_seconds' && state.dramaDir === 'desc') {
    renderTopDramasPreview(data.items);
  }
}

async function fetchTopDramasPreview() {
  if (state.dramaOffset === 0 && !state.dramaSearch && state.dramaStatus === 'all' && state.dramaSort === 'watch_seconds' && state.dramaDir === 'desc' && state.dramasPage) {
    renderTopDramasPreview(state.dramasPage.items);
    return;
  }
  const data = await rpc('admin_dashboard_dramas', {
    p_days: state.periodDays,
    p_sort: 'watch_seconds',
    p_dir: 'desc',
    p_search: '',
    p_status: 'all',
    p_limit: 5,
    p_offset: 0,
  });
  renderTopDramasPreview(data.items);
}

async function fetchSystem() {
  const req = ++systemReq;
  const data = await rpc('admin_dashboard_system', { p_hours: state.sysHours });
  if (req !== systemReq) return;
  state.system = data;
  renderSystem();
  if (state.overview) {
    renderOverviewKpis();
    renderOverviewHealth();
  }
}

export async function openDramaEpisodes(dramaId) {
  state.selectedDramaId = dramaId;
  switchSubtab('content', { skipLoad: true });
  hide($('#dash-dramas-list-view'));
  show($('#dash-episodes-view'));
  $('#dash-ep-title').textContent = 'Đang tải chi tiết tập phim…';
  $('#dash-ep-subtitle').textContent = '';
  fill($('#dash-episodes-body'), []);
  const req = ++episodesReq;
  try {
    setError();
    const data = await rpc('admin_dashboard_episodes', { p_drama_id: dramaId, p_days: state.periodDays });
    if (req !== episodesReq) return;
    state.episodesData = data;
    renderEpisodesDetail();
  } catch (err) {
    if (req !== episodesReq) return;
    setError(err);
  }
}

export async function runLiveProbe({ reloadSystem = true } = {}) {
  const req = ++probeReq;
  const btn = $('#dash-run-probe');
  const errBox = $('#dash-probe-error');
  const badge = $('#dash-probe-overall');
  if (btn) btn.disabled = true;
  if (errBox) hide(errBox);
  if (badge) {
    badge.className = 'admin-badge';
    badge.textContent = 'Đang đo…';
  }
  state.probeRanOnce = true;

  const started = perfNow();
  try {
    const result = await callFunction('admin-health', {});
    if (req !== probeReq) return;
    const browserRttMs = Math.max(0, Math.round(perfNow() - started));
    state.probe = { ...result, browser_rtt_ms: browserRttMs };
    renderProbe();
    if (reloadSystem) await fetchSystem().catch(() => {});
  } catch (err) {
    if (req !== probeReq) return;
    const browserRttMs = Math.max(0, Math.round(perfNow() - started));
    if (badge) {
      badge.className = 'admin-badge warn';
      badge.textContent = 'Lỗi probe';
    }
    const code = err?.code ?? err?.message;
    const msg = code === 'MFA_REQUIRED'
      ? 'Cần xác thực 2FA (aal2) để chạy admin-health.'
      : code === 'FORBIDDEN'
        ? 'Tài khoản không có quyền chạy admin-health.'
        : `Không gọi được Edge Function admin-health (${code ?? 'NETWORK'}, ${formatMs(browserRttMs)}). Hãy triển khai hàm admin-health hoặc chạy npm run functions ở máy local.`;
    if (errBox) show(errBox, msg);
  } finally {
    if (btn && req === probeReq) btn.disabled = false;
  }
}

export async function loadDashboard({ silent = false } = {}) {
  if (!silent) setError();
  const refreshBtn = $('#dash-refresh');
  if (refreshBtn && !silent) refreshBtn.disabled = true;
  try {
    const jobs = [fetchOverview(), fetchSystem()];
    if (state.subtab === 'content') {
      if (state.selectedDramaId) jobs.push(openDramaEpisodes(state.selectedDramaId));
      else jobs.push(fetchDramas());
    } else {
      jobs.push(fetchDramas().then(() => fetchTopDramasPreview()));
    }
    await Promise.all(jobs);
    stampUpdated();
  } catch (err) {
    setError(err);
  } finally {
    if (refreshBtn && !silent) refreshBtn.disabled = false;
  }
}

// ------------------------------------------------------------------ rendering: overview

function kpiCard({ label, value, sub = '', delta = null, tone = '' }) {
  return h('div', { class: `dash-kpi ${tone ? `dash-kpi-${tone}` : ''}`.trim() },
    h('div', { class: 'dash-kpi-label' }, label),
    h('strong', { class: 'dash-kpi-value' }, value),
    delta ? h('div', { class: `dash-delta dash-delta-${delta.cls}` }, delta.text) : null,
    sub ? h('div', { class: 'dash-kpi-sub small muted' }, sub) : null,
  );
}

function overallP95Info() {
  const sources = state.system?.latency_by_source ?? [];
  const totalSamples = sources.reduce((sum, s) => sum + (Number(s.total_count) || 0), 0);
  const totalErrors = sources.reduce((sum, s) => sum + (Number(s.error_count) || 0), 0);
  const apiSources = sources.filter((s) => s.source === 'edge' || s.source === 'web_rpc' || s.source === 'probe');
  const maxP95 = (apiSources.length ? apiSources : sources).reduce((m, s) => Math.max(m, Number(s.p95_ms) || 0), 0);
  const video = sources.find((s) => s.source === 'web_video');
  return {
    totalSamples,
    totalErrors,
    errorRate: totalSamples > 0 ? (totalErrors / totalSamples) * 100 : null,
    p95: totalSamples > 0 ? maxP95 : null,
    videoP95: video?.p95_ms ?? null,
  };
}

function renderAlerts() {
  const box = $('#dash-alerts');
  const ops = state.overview?.operations;
  if (!box || !ops) return;
  const chips = [];
  if (ops.maintenance_enabled) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip warn', onclick: () => state.onNavigateTab('app') },
      '⚠ Chế độ bảo trì app đang BẬT'));
  }
  if (ops.orders_review > 0) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip danger', onclick: () => switchSubtab('business') },
      `💳 ${fmtInt(ops.orders_review)} đơn cần đối soát tay (review)`));
  }
  if (ops.deletions_urgent > 0) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip danger', onclick: () => state.onNavigateTab('deletions') },
      `🗑 ${fmtInt(ops.deletions_urgent)} yêu cầu xoá TK sắp quá hạn (≤3 ngày)`));
  } else if (ops.deletions_pending > 0) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip info', onclick: () => state.onNavigateTab('deletions') },
      `🗑 ${fmtInt(ops.deletions_pending)} yêu cầu xoá TK đang chờ`));
  }
  if (ops.reports_new > 0) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip warn', onclick: () => state.onNavigateTab('reports') },
      `🚩 ${fmtInt(ops.reports_new)} báo lỗi tập phim mới`));
  }
  const emailFail = Number(ops.email_outbox?.failed ?? 0);
  const pushFail = Number(ops.mobile_push_jobs?.failed_24h ?? 0) + Number(ops.web_push_jobs?.failed_24h ?? 0);
  if (emailFail > 0 || pushFail > 0) {
    chips.push(h('button', { type: 'button', class: 'dash-alert-chip warn', onclick: () => switchSubtab('system') },
      `📨 Hàng đợi lỗi: ${emailFail} email · ${pushFail} push (24h)`));
  }
  if (!chips.length) {
    hide(box);
    return;
  }
  fill(box, chips);
  show(box);
}

function renderOverviewKpis() {
  const ov = state.overview;
  if (!ov) return;
  const { users: u, content: c, revenue: r } = ov;
  const lat = overallP95Info();
  const dbHit = state.system?.database?.cache_hit_ratio;
  const latTone = lat.p95 != null && lat.p95 >= 3000 ? 'danger'
    : (lat.p95 != null && lat.p95 >= 1000) || (lat.errorRate != null && lat.errorRate >= 5) ? 'warn'
      : lat.p95 != null ? 'ok' : '';

  fill($('#dash-kpis'), [
    kpiCard({
      label: 'Tổng thời lượng xem',
      value: formatWatchTime(c.watch_seconds_period),
      delta: computeDelta(c.watch_seconds_period, c.prev_watch_seconds_period),
      sub: `TB/TK: ${formatWatchTime(c.avg_watch_seconds_per_viewer)} · Khách web: ${formatWatchShort(c.guest_watch_seconds_period)}`,
    }),
    kpiCard({
      label: 'Người xem',
      value: fmtInt(c.viewer_days_period),
      delta: computeDelta(c.viewer_days_period, c.prev_viewer_days_period),
      sub: `${fmtInt(c.unique_registered_viewers_period)} TK duy nhất · Xem hết: ${formatPct(c.avg_completion_rate)}`,
    }),
    kpiCard({
      label: 'Lượt phát tập',
      value: fmtInt(c.plays_period),
      delta: computeDelta(c.plays_period, c.prev_plays_period),
      sub: `Tổng tích luỹ: ${fmtInt(c.all_time_plays)} · ${fmtInt(c.published_dramas)} phim / ${fmtInt(c.total_episodes)} tập`,
    }),
    kpiCard({
      label: 'Người dùng (DAU hôm nay)',
      value: fmtInt(u.dau),
      delta: computeDelta(u.new_registered, u.prev_new_registered),
      sub: `TK: ${fmtInt(u.dau_registered)} · Khách: ${fmtInt(u.dau_guests)} · WAU: ${fmtInt(u.wau_registered)} · VIP: ${fmtInt(u.active_vip)}`,
    }),
    kpiCard({
      label: 'Doanh thu T-Kassa',
      value: formatRub(r.paid_kopecks_period),
      delta: computeDelta(r.paid_kopecks_period, r.prev_paid_kopecks_period),
      sub: `${fmtInt(r.paid_orders_period)} đơn đã trả (${formatPct(r.order_conversion_rate)}) · Mở khoá: ${fmtInt(r.unlocks_period)}`,
      tone: r.paid_kopecks_period > 0 ? 'gold' : '',
    }),
    kpiCard({
      label: `Độ trễ API P95 (${state.sysHours >= 48 ? `${Math.round(state.sysHours / 24)} ngày` : `${state.sysHours}h`})`,
      value: lat.p95 != null ? formatMs(lat.p95) : 'Chưa có mẫu',
      sub: lat.totalSamples > 0
        ? `${fmtInt(lat.totalSamples)} mẫu · Lỗi: ${formatPct(lat.errorRate)} · DB cache: ${formatPct(dbHit)}`
        : `DB cache hit: ${formatPct(dbHit)} · Mở tab Hệ thống để probe`,
      tone: latTone,
    }),
  ]);
}

function renderTrendChart() {
  const series = state.overview?.daily_series ?? [];
  const meta = TREND_METRICS[state.trendMetric] ?? TREND_METRICS.watch_seconds;
  const total = series.reduce((sum, d) => sum + (Number(d[state.trendMetric]) || 0), 0);
  $('#dash-trend-caption').textContent = `${meta.label} · Tổng ${state.periodDays} ngày: ${meta.format(total)}`;
  renderBarChart($('#dash-trend-chart'), series, {
    valueOf: (d) => d[state.trendMetric],
    labelOf: (d) => shortDay(d.day),
    tooltipOf: (d, v) => `${shortDay(d.day)}: ${meta.format(v)}`,
    formatY: (v) => meta.short(v),
    colorClassOf: () => meta.color,
  });
}

function renderTopDramasPreview(items = []) {
  const box = $('#dash-top-dramas');
  if (!box) return;
  const top = (items ?? []).slice(0, 5);
  if (!top.length) {
    fill(box, h('p', { class: 'muted small' }, 'Chưa có dữ liệu phim trong kỳ.'));
    return;
  }
  const maxWatch = Math.max(1, ...top.map((d) => Number(d.watch_seconds_period) || 0));
  fill(box, h('ul', { class: 'dash-rank-list' }, top.map((d, i) => {
    const share = ((Number(d.watch_seconds_period) || 0) / maxWatch) * 100;
    return h('li', { class: 'dash-rank-item' },
      h('div', { class: 'dash-rank-row' },
        h('span', { class: 'dash-rank-idx' }, `#${i + 1}`),
        h('button', { type: 'button', class: 'dash-link-btn', onclick: () => openDramaEpisodes(d.id) }, d.title),
        h('strong', { class: 'dash-rank-val' }, formatWatchShort(d.watch_seconds_period)),
      ),
      progressBar(share, i === 0 ? 'accent' : 'gold'),
      h('div', { class: 'small muted dash-rank-meta' },
        `${fmtInt(d.plays_period)} lượt phát · ${fmtInt(d.viewers_period)} người xem/ngày · Xem hết: ${formatPct(d.completion_rate)} · Giữ chân: ${formatPct(d.retention_rate)}`),
    );
  })));
}

function renderOverviewHealth() {
  const box = $('#dash-overview-health');
  const ov = state.overview;
  if (!box || !ov) return;
  const db = state.system?.database;
  const conn = db?.connections;
  const r = ov.revenue;
  const paidTotal = Math.max(1, (Number(r.vip_kopecks_period) || 0) + (Number(r.coins_kopecks_period) || 0));
  const vipPct = r.paid_kopecks_period > 0 ? Math.round(((Number(r.vip_kopecks_period) || 0) / paidTotal) * 100) : 0;
  const ops = ov.operations;
  const pushPending = Number(ops.mobile_push_jobs?.pending ?? 0) + Number(ops.web_push_jobs?.pending ?? 0);

  fill(box, h('dl', { class: 'dash-kv' },
    h('div', {}, h('dt', {}, 'PostgreSQL cache hit'), h('dd', {}, db?.cache_hit_ratio != null ? formatPct(db.cache_hit_ratio) : '—')),
    h('div', {}, h('dt', {}, 'Kết nối DB'), h('dd', {}, conn ? `${conn.active} active / ${conn.total} / ${conn.max_connections} max` : '—')),
    h('div', {}, h('dt', {}, 'Dung lượng DB'), h('dd', {}, db ? formatBytes(db.size_bytes) : '—')),
    h('div', {}, h('dt', {}, 'Cập nhật xếp hạng'), h('dd', {}, formatAge(ops.rank_refreshed_at))),
    h('div', {}, h('dt', {}, 'Cơ cấu doanh thu'), h('dd', {}, r.paid_kopecks_period > 0 ? `VIP ${vipPct}% (${formatRub(r.vip_kopecks_period)}) · Xu ${100 - vipPct}%` : 'Chưa có đơn')),
    h('div', {}, h('dt', {}, 'Hàng đợi Push / Email'), h('dd', {}, `${fmtInt(pushPending)} push · ${fmtInt(ops.email_outbox?.pending ?? 0)} email chờ`)),
    h('div', {}, h('dt', {}, 'Đăng ký Push'), h('dd', {}, `iOS ${fmtInt(ov.users.push_subscribers?.ios)} · Android ${fmtInt(ov.users.push_subscribers?.android)} · Web ${fmtInt(ov.users.push_subscribers?.web)}`)),
    h('div', {}, h('dt', {}, 'Mở khoá / Xu tiêu'), h('dd', {}, `${fmtInt(r.unlocks_period)} tập · ${fmtInt(r.coins_spent_period)} xu`)),
  ));
}

function renderOverview() {
  renderAlerts();
  renderOverviewKpis();
  renderTrendChart();
  renderOverviewHealth();
}

// ------------------------------------------------------------------ rendering: dramas & episodes

function renderDramasTable() {
  const page = state.dramasPage;
  const body = $('#dash-dramas-body');
  const meta = $('#dash-dramas-meta');
  if (!page || !body) return;
  const items = page.items ?? [];
  const total = Number(page.total) || 0;
  meta.textContent = total
    ? `Hiển thị ${state.dramaOffset + 1}–${state.dramaOffset + items.length} / ${fmtInt(total)} bộ phim (kỳ ${page.period_days} ngày)`
    : 'Không có bộ phim nào khớp bộ lọc.';

  $('#dash-dramas-prev').disabled = state.dramaOffset <= 0;
  $('#dash-dramas-next').disabled = state.dramaOffset + items.length >= total;

  if (!items.length) {
    fill(body, h('tr', {}, h('td', { colspan: '11', class: 'muted' }, 'Không có dữ liệu phim.')));
    return;
  }

  fill(body, items.map((d) => h('tr', {},
    h('td', {},
      h('button', { type: 'button', class: 'dash-link-btn', onclick: () => openDramaEpisodes(d.id) }, d.title),
      h('div', { class: 'small muted dash-row-sub' },
        `${d.episode_count} tập · miễn phí ${d.free_episodes} · `,
        d.is_published ? h('span', { class: 'admin-badge ok' }, 'công bố') : h('span', { class: 'admin-badge' }, 'ẩn'),
        Number(d.age_rating) >= 18 ? [' ', h('span', { class: 'admin-badge warn' }, '18+')] : null,
      ),
    ),
    h('td', { class: 'num' },
      h('strong', {}, formatWatchShort(d.watch_seconds_period)),
      h('div', { class: 'small muted' }, `Tổng: ${formatWatchShort(d.watch_seconds_all_time)}`),
    ),
    h('td', { class: 'num' },
      h('strong', {}, fmtInt(d.plays_period)),
      h('div', { class: 'small muted' }, `Tổng: ${fmtInt(d.plays_all_time)}`),
    ),
    h('td', { class: 'num' },
      h('strong', {}, fmtInt(d.viewers_period)),
      h('div', { class: 'small muted' }, `${fmtInt(d.unique_registered_viewers_period)} TK`),
    ),
    h('td', { class: 'num' }, formatWatchShort(d.avg_watch_seconds_per_viewer)),
    h('td', { class: 'num' },
      h('div', {}, formatPct(d.completion_rate)),
      d.completion_rate != null ? progressBar(d.completion_rate, 'ok') : null,
    ),
    h('td', { class: 'num' },
      h('div', {}, formatPct(d.retention_rate)),
      d.retention_viewers > 0 ? h('div', { class: 'small muted' }, `${d.retention_retained}/${d.retention_viewers}`) : null,
    ),
    h('td', { class: 'num' },
      d.feed_shown > 0
        ? [h('div', {}, formatPct(d.feed_ctr)), h('div', { class: 'small muted' }, `skip ${formatPct(d.feed_skip_rate)}`)]
        : '—',
    ),
    h('td', { class: 'num' },
      h('div', {}, `${fmtInt(d.unlocks_period)} tập`),
      h('div', { class: 'small muted' }, `${fmtInt(d.coins_earned_period)} xu`),
    ),
    h('td', { class: 'num' },
      d.open_reports > 0 ? h('span', { class: 'admin-badge warn' }, fmtInt(d.open_reports)) : '0',
    ),
    h('td', { class: 'admin-row-actions' },
      h('button', { type: 'button', class: 'btn btn-ghost', onclick: () => openDramaEpisodes(d.id) }, 'Tập →'),
    ),
  )));
}

function renderEpisodesDetail() {
  const data = state.episodesData;
  if (!data) return;
  const d = data.drama;
  const eps = data.episodes ?? [];
  const series = data.daily_series ?? [];

  $('#dash-ep-title').textContent = d.title;
  $('#dash-ep-subtitle').textContent = `${d.episode_count} tập · Miễn phí ${d.free_episodes} tập đầu · Giá ${d.episode_price} xu/tập · Tổng độ dài gốc: ${formatWatchTime(d.total_duration_seconds)} · ${d.is_published ? 'Đang công bố' : 'Đang ẩn'}`;

  const totalWatchP = eps.reduce((s, e) => s + (Number(e.watch_seconds_period) || 0), 0);
  const totalPlaysP = eps.reduce((s, e) => s + (Number(e.plays_period) || 0), 0);
  const totalCompP = eps.reduce((s, e) => s + (Number(e.completions_period) || 0), 0);
  const totalUnlocksP = eps.reduce((s, e) => s + (Number(e.unlocks_period) || 0), 0);
  const totalOpenRep = eps.reduce((s, e) => s + (Number(e.open_reports) || 0), 0);

  fill($('#dash-ep-kpis'), [
    kpiCard({ label: `Thời lượng xem (${data.period_days} ngày)`, value: formatWatchTime(totalWatchP) }),
    kpiCard({ label: `Lượt phát (${data.period_days} ngày)`, value: fmtInt(totalPlaysP), sub: `Toàn thời gian: ${fmtInt(d.plays_all_time)}` }),
    kpiCard({ label: 'Lượt xem hết tập', value: fmtInt(totalCompP) }),
    kpiCard({ label: 'Mở khoá trong kỳ', value: fmtInt(totalUnlocksP), tone: totalUnlocksP > 0 ? 'gold' : '' }),
    kpiCard({ label: 'Báo lỗi đang mở', value: fmtInt(totalOpenRep), tone: totalOpenRep > 0 ? 'warn' : '' }),
  ]);

  renderBarChart($('#dash-ep-funnel-chart'), eps, {
    height: 200,
    maxValue: 100,
    valueOf: (e) => e.retention_vs_ep1 ?? 0,
    labelOf: (e) => `T${e.episode_number}`,
    tooltipOf: (e) => `Tập ${e.episode_number} (${e.is_free ? 'Miễn phí' : 'Trả phí'}): ${formatPct(e.retention_vs_ep1)} so với tập 1 · ${fmtInt(e.plays_period)} lượt phát kỳ này`,
    formatY: (v) => `${Math.round(v)}%`,
    colorClassOf: (e) => (e.is_free ? 'accent' : 'gold'),
    emptyText: 'Chưa có lượt xem tập 1 để dựng phễu giữ chân.',
  });

  const seriesWatch = series.reduce((s, x) => s + (Number(x.watch_seconds) || 0), 0);
  $('#dash-ep-daily-caption').textContent = `Tổng ${formatWatchTime(seriesWatch)} trong ${data.period_days} ngày`;
  renderBarChart($('#dash-ep-daily-chart'), series, {
    height: 200,
    valueOf: (x) => x.watch_seconds,
    labelOf: (x) => shortDay(x.day),
    tooltipOf: (x, v) => `${shortDay(x.day)}: ${formatWatchTime(v)} · ${fmtInt(x.plays)} lượt phát · ${fmtInt(x.viewers)} người xem`,
    formatY: (v) => formatWatchShort(v),
    colorClassOf: () => 'ok',
  });

  const body = $('#dash-episodes-body');
  if (!eps.length) {
    fill(body, h('tr', {}, h('td', { colspan: '11', class: 'muted' }, 'Bộ phim này chưa có tập nào.')));
    return;
  }

  fill(body, eps.map((e) => h('tr', { class: e.episode_number === d.free_episodes + 1 ? 'dash-paywall-row' : '' },
    h('td', {},
      h('strong', {}, `Tập ${e.episode_number}`),
      e.title ? h('div', { class: 'small muted' }, e.title) : null,
    ),
    h('td', {}, e.is_free ? h('span', { class: 'admin-badge ok' }, 'Miễn phí') : h('span', { class: 'admin-badge gold' }, 'Trả phí')),
    h('td', { class: 'num' }, formatClock(e.duration_seconds)),
    h('td', { class: 'num' },
      h('strong', {}, fmtInt(e.plays_period)),
      h('div', { class: 'small muted' }, `Tổng: ${fmtInt(e.plays_all_time)}`),
    ),
    h('td', { class: 'num' },
      `${fmtInt(e.registered_viewers_period)} / ${fmtInt(e.guest_viewers_period)}`,
      h('div', { class: 'small muted' }, `TK tổng: ${fmtInt(e.unique_registered_viewers_all_time)}`),
    ),
    h('td', { class: 'num' },
      h('strong', {}, formatWatchShort(e.watch_seconds_period)),
      h('div', { class: 'small muted' }, `Tổng: ${formatWatchShort(e.watch_seconds_all_time)}`),
    ),
    h('td', { class: 'num' },
      e.avg_position_seconds > 0
        ? [h('div', {}, formatClock(e.avg_position_seconds)), h('div', { class: 'small muted' }, formatPct(e.avg_watch_pct))]
        : '—',
    ),
    h('td', { class: 'num' },
      h('div', {}, formatPct(e.completion_rate)),
      e.completion_rate != null ? progressBar(e.completion_rate, 'ok') : null,
    ),
    h('td', { class: 'num' },
      h('div', {}, formatPct(e.retention_vs_ep1)),
      e.retention_vs_ep1 != null ? progressBar(e.retention_vs_ep1, e.is_free ? 'accent' : 'gold') : null,
    ),
    h('td', { class: 'num' }, e.is_free ? '—' : `${fmtInt(e.unlocks_period)} / ${fmtInt(e.unlocks_all_time)}`),
    h('td', { class: 'num' },
      e.open_reports > 0 ? h('span', { class: 'admin-badge warn' }, `${e.open_reports} mở`) : (e.total_reports > 0 ? `${e.total_reports} cũ` : '0'),
    ),
  )));
}

// ------------------------------------------------------------------ rendering: system & latency

function latencyTone(p95, errRate) {
  if ((p95 != null && p95 >= 3000) || (errRate != null && errRate >= 5)) return 'danger';
  if ((p95 != null && p95 >= 1000) || (errRate != null && errRate >= 1)) return 'warn';
  return 'ok';
}

function renderProbe() {
  const grid = $('#dash-probe-grid');
  const badge = $('#dash-probe-overall');
  const meta = $('#dash-probe-meta');
  if (!grid) return;
  const p = state.probe;
  if (!p) {
    fill(grid, h('p', { class: 'muted small' }, 'Bấm «Chạy kiểm tra live» để đo trực tiếp độ trễ các dịch vụ backend và CDN.'));
    return;
  }
  const ok = p.overall === 'ok';
  badge.className = `admin-badge ${ok ? 'ok' : 'warn'}`;
  badge.textContent = ok ? 'Tất cả ổn định' : 'Có dịch vụ chậm/lỗi';
  meta.textContent = `Đo lúc ${new Date(p.checked_at).toLocaleTimeString('vi-VN')}`;

  const cards = [
    ...(p.probes ?? []).map((item) => {
      const cls = item.skipped ? '' : !item.ok ? 'danger' : item.latency_ms >= 1000 ? 'warn' : 'ok';
      const statusText = item.skipped ? 'Bỏ qua' : !item.ok ? 'Lỗi' : item.latency_ms >= 1000 ? 'Chậm' : 'Tốt';
      return h('div', { class: `dash-probe-card ${cls ? `dash-kpi-${cls}` : ''}`.trim() },
        h('div', { class: 'dash-probe-head' },
          h('span', { class: 'dash-kpi-label' }, item.label),
          h('span', { class: `admin-badge ${cls === 'ok' ? 'ok' : cls ? 'warn' : ''}`.trim() }, statusText),
        ),
        h('strong', { class: 'dash-probe-ms' }, item.skipped ? '—' : formatMs(item.latency_ms)),
        h('div', { class: 'small muted' }, item.detail),
      );
    }),
    h('div', { class: 'dash-probe-card dash-kpi-ok' },
      h('div', { class: 'dash-probe-head' },
        h('span', { class: 'dash-kpi-label' }, 'RTT trình duyệt → Edge'),
        h('span', { class: 'admin-badge ok' }, 'E2E'),
      ),
      h('strong', { class: 'dash-probe-ms' }, formatMs(p.browser_rtt_ms)),
      h('div', { class: 'small muted' }, `Xử lý trong Edge: ${formatMs(p.edge_total_ms)}`),
    ),
  ];
  fill(grid, cards);
}

function renderSystem() {
  const sys = state.system;
  if (!sys) return;
  renderProbe();

  const bySrc = new Map((sys.latency_by_source ?? []).map((s) => [s.source, s]));
  fill($('#dash-latency-sources'), ['edge', 'web_rpc', 'web_video', 'probe'].map((src) => {
    const row = bySrc.get(src);
    const meta = SOURCE_META[src];
    if (!row) {
      return kpiCard({ label: meta.label, value: '—', sub: 'Chưa có mẫu trong cửa sổ' });
    }
    return kpiCard({
      label: `${meta.label} (P95)`,
      value: formatMs(row.p95_ms),
      sub: `P50: ${formatMs(row.p50_ms)} · P99: ${formatMs(row.p99_ms)} · ${fmtInt(row.total_count)} mẫu · Lỗi: ${formatPct(row.error_rate)}`,
      tone: latencyTone(row.p95_ms, row.error_rate),
    });
  }));

  const stepLabel = sys.step_hours >= 24 ? 'theo ngày' : sys.step_hours > 1 ? `mỗi ${sys.step_hours} giờ` : 'theo giờ';
  $('#dash-lat-caption').textContent = `Cửa sổ ${sys.window_hours >= 48 ? `${Math.round(sys.window_hours / 24)} ngày` : `${sys.window_hours} giờ`} (${stepLabel}, giờ địa phương)`;
  renderLatencyChart($('#dash-latency-chart'), sys.latency_series, {
    sourceFilter: state.latSourceFilter,
    stepHours: sys.step_hours ?? 1,
  });

  const rows = (sys.latency_summary ?? []).filter((r) => state.latSourceFilter === 'all' || r.source === state.latSourceFilter);
  const latBody = $('#dash-latency-body');
  if (!rows.length) {
    fill(latBody, h('tr', {}, h('td', { colspan: '9', class: 'muted' }, 'Chưa có mẫu latency trong cửa sổ này.')));
  } else {
    fill(latBody, rows.map((r) => {
      const tone = latencyTone(r.p95_ms, r.error_rate);
      const src = SOURCE_META[r.source] ?? { label: r.source, cls: '' };
      return h('tr', {},
        h('td', {}, h('span', { class: `admin-badge ${src.cls}` }, src.label)),
        h('td', {}, h('code', { class: 'dash-code' }, r.name)),
        h('td', { class: 'num' }, fmtInt(r.total_count)),
        h('td', { class: 'num' },
          r.error_count > 0
            ? h('span', { class: `admin-badge ${r.error_rate >= 1 ? 'warn' : ''}`.trim() }, `${fmtInt(r.error_count)} (${formatPct(r.error_rate)})`)
            : '0',
        ),
        h('td', { class: 'num' }, formatMs(r.avg_ms)),
        h('td', { class: 'num' }, formatMs(r.p50_ms)),
        h('td', { class: 'num' }, h('span', { class: `dash-lat-pill dash-lat-${tone}` }, formatMs(r.p95_ms))),
        h('td', { class: 'num' }, formatMs(r.p99_ms)),
        h('td', { class: 'num' }, formatMs(r.max_ms)),
      );
    }));
  }

  const db = sys.database ?? {};
  const conn = db.connections ?? {};
  $('#dash-db-version').textContent = db.version ? `PostgreSQL ${db.version}` : '';
  const hitTone = db.cache_hit_ratio == null ? '' : db.cache_hit_ratio >= 98 ? 'ok' : db.cache_hit_ratio >= 92 ? 'warn' : 'danger';
  const connRatio = conn.max_connections ? (conn.total / conn.max_connections) * 100 : 0;
  fill($('#dash-db-kpis'), [
    kpiCard({ label: 'Buffer Cache Hit', value: formatPct(db.cache_hit_ratio), sub: 'Mục tiêu ≥ 98%', tone: hitTone }),
    kpiCard({
      label: 'Kết nối (Active / Tổng)',
      value: `${fmtInt(conn.active)} / ${fmtInt(conn.total)}`,
      sub: `Max: ${fmtInt(conn.max_connections)} · Idle-in-tx: ${fmtInt(conn.idle_in_tx)} · Waiting: ${fmtInt(conn.waiting)}`,
      tone: connRatio >= 80 ? 'danger' : connRatio >= 60 ? 'warn' : 'ok',
    }),
    kpiCard({
      label: 'Truy vấn lâu nhất đang chạy',
      value: formatMs(db.longest_query_ms),
      tone: db.longest_query_ms >= 5000 ? 'danger' : db.longest_query_ms >= 1000 ? 'warn' : '',
    }),
    kpiCard({ label: 'Dung lượng DB', value: formatBytes(db.size_bytes), sub: `Uptime: ${formatUptime(db.uptime_seconds)}` }),
    kpiCard({ label: 'Giao dịch Commit / Rollback', value: fmtCompact(db.xact_commit), sub: `Rollback: ${fmtInt(db.xact_rollback)} (${formatPct(db.rollback_ratio)})` }),
    kpiCard({
      label: 'Deadlocks / Temp files',
      value: `${fmtInt(db.deadlocks)} / ${fmtInt(db.temp_files)}`,
      sub: `Temp bytes: ${formatBytes(db.temp_bytes)}`,
      tone: db.deadlocks > 0 ? 'warn' : '',
    }),
  ]);

  const w = sys.workers ?? {};
  $('#dash-reco-freshness').textContent = `Làm mới xếp hạng: ${formatAge(w.rank_refreshed_at)} · Co-watch gợi ý: ${formatAge(w.cowatch_refreshed_at)}`;
  const workerRows = [
    ['Email xác nhận thanh toán', w.email_outbox],
    ['Mobile Push (APNs / FCM)', w.mobile_push],
    ['Web Push (trình duyệt)', w.web_push],
  ];
  fill($('#dash-workers-body'), workerRows.map(([label, q]) => h('tr', {},
    h('td', {}, label),
    h('td', { class: 'num' }, fmtInt(q?.pending)),
    h('td', { class: 'num' }, fmtInt(q?.sending)),
    h('td', { class: 'num' }, fmtInt(q?.sent)),
    h('td', { class: 'num' }, (q?.failed ?? 0) > 0 ? h('span', { class: 'admin-badge warn' }, fmtInt(q.failed)) : '0'),
    h('td', { class: 'num' }, formatSec(q?.avg_sec)),
    h('td', { class: 'num' }, formatSec(q?.p95_sec)),
    h('td', { class: 'num' }, q?.oldest_pending_sec > 0 ? h('span', { class: q.oldest_pending_sec > 300 ? 'admin-badge warn' : '' }, formatSec(q.oldest_pending_sec)) : '—'),
  )));

  const slow = sys.slow_queries ?? {};
  const slowBody = $('#dash-slow-body');
  if (!slow.available) {
    $('#dash-slow-note').textContent = 'Extension pg_stat_statements chưa bật hoặc không đủ quyền đọc trên DB này.';
    fill(slowBody, h('tr', {}, h('td', { colspan: '7', class: 'muted' }, 'Không có dữ liệu pg_stat_statements.')));
  } else if (!slow.items?.length) {
    $('#dash-slow-note').textContent = 'Xếp theo thời gian thực thi trung bình (mean_exec_time).';
    fill(slowBody, h('tr', {}, h('td', { colspan: '7', class: 'muted' }, 'Chưa có truy vấn nào được thống kê.')));
  } else {
    $('#dash-slow-note').textContent = `Top ${slow.items.length} truy vấn có mean_exec_time cao nhất (tham số đã được Postgres ẩn hoá).`;
    fill(slowBody, slow.items.map((q) => h('tr', {},
      h('td', { class: 'dash-sql-cell' }, h('code', { class: 'dash-code' }, q.query_preview)),
      h('td', { class: 'num' }, fmtInt(q.calls)),
      h('td', { class: 'num' }, h('span', { class: `dash-lat-pill dash-lat-${latencyTone(q.mean_ms, 0)}` }, formatMs(q.mean_ms))),
      h('td', { class: 'num' }, formatMs(q.max_ms)),
      h('td', { class: 'num' }, formatMs(q.total_ms)),
      h('td', { class: 'num' }, q.rows_per_call != null ? dec1Fmt.format(q.rows_per_call) : '—'),
      h('td', { class: 'num' }, formatPct(q.shared_hit_ratio)),
    )));
  }

  const tables = sys.top_tables ?? [];
  fill($('#dash-tables-body'), tables.length
    ? tables.map((t) => h('tr', {},
      h('td', {}, h('code', { class: 'dash-code' }, t.table_name)),
      h('td', { class: 'num' }, fmtInt(t.est_rows)),
      h('td', { class: 'num' }, fmtInt(t.dead_rows)),
      h('td', { class: 'num' }, formatBytes(t.total_bytes)),
      h('td', { class: 'num' }, fmtInt(t.seq_scan)),
      h('td', { class: 'num' }, fmtInt(t.idx_scan)),
      h('td', { class: 'num' }, formatPct(t.idx_ratio)),
      h('td', { class: 'small muted' }, formatAge(t.last_autovacuum)),
    ))
    : [h('tr', {}, h('td', { colspan: '8', class: 'muted' }, 'Không có dữ liệu bảng.'))]);
}

// ------------------------------------------------------------------ rendering: users, revenue & ops

function renderBusiness() {
  const ov = state.overview;
  if (!ov) return;
  const { users: u, revenue: r, operations: ops } = ov;

  fill($('#dash-users-kpis'), [
    kpiCard({ label: 'Tổng TK đã xác minh', value: fmtInt(u.total_registered), sub: `Khách ẩn danh: ${fmtInt(u.total_guests)}` }),
    kpiCard({ label: `Đăng ký mới (${ov.period_days} ngày)`, value: fmtInt(u.new_registered), delta: computeDelta(u.new_registered, u.prev_new_registered) }),
    kpiCard({ label: 'DAU hôm nay', value: fmtInt(u.dau), sub: `${fmtInt(u.dau_registered)} TK · ${fmtInt(u.dau_guests)} khách` }),
    kpiCard({ label: 'WAU / MAU (TK)', value: `${fmtInt(u.wau_registered)} / ${fmtInt(u.mau_registered)}`, sub: u.mau_registered > 0 ? `Stickiness DAU/MAU: ${formatPct((u.dau_registered / u.mau_registered) * 100)}` : '' }),
    kpiCard({ label: 'VIP đang hoạt động', value: fmtInt(u.active_vip), tone: u.active_vip > 0 ? 'gold' : '' }),
    kpiCard({ label: 'Tổng số dư xu', value: fmtInt(u.total_coins_balance), sub: `Điểm danh trong kỳ: ${fmtInt(u.checkins_period)}` }),
  ]);

  const iap = r.iap_period ?? {};
  fill($('#dash-revenue-kpis'), [
    kpiCard({ label: `Doanh thu T-Kassa (${ov.period_days} ngày)`, value: formatRub(r.paid_kopecks_period), delta: computeDelta(r.paid_kopecks_period, r.prev_paid_kopecks_period), tone: 'gold' }),
    kpiCard({ label: 'VIP / Gói xu', value: formatRub(r.vip_kopecks_period), sub: `Gói xu: ${formatRub(r.coins_kopecks_period)}` }),
    kpiCard({ label: 'Doanh thu tích luỹ', value: formatRub(r.all_time_paid_kopecks), sub: `${fmtInt(r.all_time_paid_orders)} đơn đã thanh toán` }),
    kpiCard({ label: 'Tỉ lệ thanh toán đơn', value: formatPct(r.order_conversion_rate), sub: `${fmtInt(r.conversion_orders?.paid)} / ${fmtInt(r.conversion_orders?.created)} đơn tạo` }),
    kpiCard({ label: 'IAP cửa hàng (iOS / Android)', value: `${fmtInt(iap.ios)} / ${fmtInt(iap.android)}`, sub: iap.dev ? `Dev test: ${fmtInt(iap.dev)}` : 'Trong kỳ báo cáo' }),
    kpiCard({ label: 'Mở khoá tập / Xu tiêu', value: fmtInt(r.unlocks_period), delta: computeDelta(r.unlocks_period, r.prev_unlocks_period), sub: `Tiêu: ${fmtInt(r.coins_spent_period)} · Cấp: ${fmtInt(r.coins_granted_period)} xu` }),
  ]);

  const fn = r.conversion_orders ?? {};
  const totalCreated = Math.max(1, Number(fn.created) || 0);
  const steps = [
    ['Đã tạo', fn.created, 'accent'],
    ['Đã thanh toán (paid)', fn.paid, 'ok'],
    ['Đang chờ (new/pending)', fn.pending, 'gold'],
    ['Thất bại (failed)', fn.failed, 'danger'],
    ['Đã huỷ (canceled)', fn.canceled, 'muted'],
    ['Hoàn tiền (refunded)', fn.refunded, 'danger'],
    ['Cần kiểm tra tay (review)', fn.review, 'danger'],
  ];
  fill($('#dash-order-funnel'), h('div', { class: 'dash-funnel' }, steps.map(([label, cnt, tone]) => {
    const n = Number(cnt) || 0;
    const pct = fn.created > 0 ? (n / totalCreated) * 100 : 0;
    return h('div', { class: 'dash-funnel-row' },
      h('div', { class: 'dash-funnel-head small' },
        h('span', {}, label),
        h('strong', {}, `${fmtInt(n)} (${fn.created > 0 ? formatPct(pct) : '0%'})`),
      ),
      progressBar(pct, tone),
    );
  })));

  const products = ov.revenue_by_product ?? [];
  fill($('#dash-products-body'), products.length
    ? products.map((p) => h('tr', {},
      h('td', {}, p.title),
      h('td', {}, h('span', { class: `admin-badge ${p.kind === 'vip' ? 'gold' : ''}`.trim() }, p.kind === 'vip' ? 'VIP' : 'Xu')),
      h('td', { class: 'num' }, fmtInt(p.orders)),
      h('td', { class: 'num' }, formatRub(p.amount_kopecks)),
    ))
    : [h('tr', {}, h('td', { colspan: '4', class: 'muted' }, 'Chưa có đơn hàng đã thanh toán trong kỳ.'))]);

  const opsCard = (title, main, sub, tab, btnText, tone = '') => h('div', { class: `dash-ops-card ${tone ? `dash-kpi-${tone}` : ''}`.trim() },
    h('div', { class: 'dash-kpi-label' }, title),
    h('strong', { class: 'dash-kpi-value' }, main),
    h('div', { class: 'small muted' }, sub),
    tab ? h('button', { type: 'button', class: 'btn btn-secondary dash-small-btn', onclick: () => state.onNavigateTab(tab) }, btnText) : null,
  );

  fill($('#dash-ops-grid'), [
    opsCard('Báo lỗi tập phim', `${fmtInt(ops.reports_new)} mới`,
      `Đang xử lý: ${fmtInt(ops.reports_in_progress)} · Đã giải quyết (kỳ): ${fmtInt(ops.reports_resolved_period)}`,
      'reports', 'Mở tab báo lỗi →', ops.reports_new > 0 ? 'warn' : 'ok'),
    opsCard('Yêu cầu xoá tài khoản', `${fmtInt(ops.deletions_pending)} chờ`,
      `Gấp (≤3 ngày): ${fmtInt(ops.deletions_urgent)} · Đã xoá (kỳ): ${fmtInt(ops.deletions_done_period)}`,
      'deletions', 'Mở tab xoá TK →', ops.deletions_urgent > 0 ? 'danger' : ''),
    opsCard('Bảo trì ứng dụng', ops.maintenance_enabled ? 'ĐANG BẬT' : 'Bình thường',
      ops.maintenance_enabled ? 'Người dùng iOS/Android đang thấy màn hình bảo trì.' : 'Ứng dụng hoạt động bình thường.',
      'app', 'Cấu hình app →', ops.maintenance_enabled ? 'warn' : 'ok'),
    opsCard('Push-уведомления', `${fmtInt((u.push_subscribers?.ios ?? 0) + (u.push_subscribers?.android ?? 0) + (u.push_subscribers?.web ?? 0))} thiết bị`,
      `Đã gửi 24h: ${fmtInt((ops.mobile_push_jobs?.sent_24h ?? 0) + (ops.web_push_jobs?.sent_24h ?? 0))} · Lỗi 24h: ${fmtInt((ops.mobile_push_jobs?.failed_24h ?? 0) + (ops.web_push_jobs?.failed_24h ?? 0))}`,
      'push', 'Mở tab Push →'),
    opsCard('Đơn hàng cần chú ý', `${fmtInt(ops.orders_review)} review`,
      `Đơn chờ quá 1 giờ: ${fmtInt(ops.orders_pending_stale)}`,
      null, '', ops.orders_review > 0 ? 'danger' : ''),
    opsCard('Email xác nhận thanh toán', `${fmtInt(ops.email_outbox?.sent_24h)} gửi (24h)`,
      `Đang chờ: ${fmtInt(ops.email_outbox?.pending)} · Lỗi: ${fmtInt(ops.email_outbox?.failed)} · TB giao: ${formatSec(ops.email_outbox?.avg_delivery_sec_24h)}`,
      null, '', (ops.email_outbox?.failed ?? 0) > 0 ? 'warn' : ''),
  ]);
}

// ------------------------------------------------------------------ CSV exports

function exportDramasCsv() {
  const items = state.dramasPage?.items ?? [];
  if (!items.length) return;
  const headers = [
    'Ten phim', 'Trang thai', 'Do tuoi', 'So tap', 'Tap mien phi', 'Gia xu',
    'Thoi luong xem ky (giay)', 'Thoi luong xem tong (giay)', 'Luot phat ky', 'Luot phat tong',
    'Nguoi xem-ngay ky', 'TK xem duy nhat ky', 'TB xem moi TK (giay)',
    'Ti le xem het (%)', 'Ti le giu chan (%)', 'Feed CTR (%)', 'Feed skip (%)',
    'Mo khoa ky', 'Xu thu ky', 'Yeu thich', 'Bao loi mo',
  ];
  const rows = items.map((d) => [
    d.title, d.is_published ? 'published' : 'draft', d.age_rating, d.episode_count, d.free_episodes, d.episode_price,
    d.watch_seconds_period, d.watch_seconds_all_time, d.plays_period, d.plays_all_time,
    d.viewers_period, d.unique_registered_viewers_period, d.avg_watch_seconds_per_viewer,
    d.completion_rate ?? '', d.retention_rate ?? '', d.feed_ctr ?? '', d.feed_skip_rate ?? '',
    d.unlocks_period, d.coins_earned_period, d.favorites_count, d.open_reports,
  ]);
  downloadCsv(`dramaru-phim-${state.periodDays}d.csv`, headers, rows);
}

function exportEpisodesCsv() {
  const data = state.episodesData;
  if (!data?.episodes?.length) return;
  const headers = [
    'Tap', 'Ten tap', 'Loai', 'Do dai (giay)', 'Luot phat ky', 'Luot phat tong',
    'TK xem ky', 'Khach xem ky', 'Thoi luong xem ky (giay)', 'Thoi luong xem tong (giay)',
    'Vi tri xem TB (giay)', 'Xem TB (%)', 'Hoan thanh (%)', 'Giu chan vs tap 1 (%)',
    'Mo khoa ky', 'Mo khoa tong', 'Bao loi mo',
  ];
  const rows = data.episodes.map((e) => [
    e.episode_number, e.title ?? '', e.is_free ? 'free' : 'paid', e.duration_seconds,
    e.plays_period, e.plays_all_time, e.registered_viewers_period, e.guest_viewers_period,
    e.watch_seconds_period, e.watch_seconds_all_time, e.avg_position_seconds,
    e.avg_watch_pct ?? '', e.completion_rate ?? '', e.retention_vs_ep1 ?? '',
    e.unlocks_period, e.unlocks_all_time, e.open_reports,
  ]);
  downloadCsv(`dramaru-tap-${data.drama.id.slice(0, 8)}-${state.periodDays}d.csv`, headers, rows);
}

// ------------------------------------------------------------------ navigation & wiring

function switchSubtab(name, { skipLoad = false } = {}) {
  state.subtab = name;
  for (const btn of document.querySelectorAll('.dash-subtab')) {
    btn.setAttribute('aria-selected', String(btn.dataset.dashTab === name));
  }
  for (const panel of ['overview', 'content', 'system', 'business']) {
    const el = $(`#dash-panel-${panel}`);
    if (el) el.hidden = panel !== name;
  }
  if (skipLoad) return;
  if (name === 'content' && !state.selectedDramaId && !state.dramasPage) {
    fetchDramas().catch(setError);
  }
  if (name === 'system' && !state.probeRanOnce) {
    runLiveProbe({ reloadSystem: true });
  }
}

export function setDashboardActive(active) {
  state.active = Boolean(active);
  syncAutoRefresh();
}

export function initDashboard({ onNavigateTab = () => {} } = {}) {
  state.onNavigateTab = onNavigateTab;

  for (const btn of document.querySelectorAll('.dash-subtab')) {
    btn.addEventListener('click', () => switchSubtab(btn.dataset.dashTab));
  }

  $('#dash-period').addEventListener('change', (e) => {
    state.periodDays = Number(e.target.value) || 30;
    state.dramaOffset = 0;
    loadDashboard();
  });

  $('#dash-refresh').addEventListener('click', () => loadDashboard());
  $('#dash-autorefresh').addEventListener('change', syncAutoRefresh);

  $('#dash-goto-content').addEventListener('click', () => switchSubtab('content'));
  $('#dash-goto-system').addEventListener('click', () => switchSubtab('system'));

  for (const pill of document.querySelectorAll('#dash-trend-metric .dash-pill')) {
    pill.addEventListener('click', () => {
      state.trendMetric = pill.dataset.metric;
      for (const p of document.querySelectorAll('#dash-trend-metric .dash-pill')) {
        p.setAttribute('aria-pressed', String(p === pill));
      }
      renderTrendChart();
    });
  }

  $('#dash-drama-search').addEventListener('input', (e) => {
    state.dramaSearch = e.target.value.trim();
    state.dramaOffset = 0;
    if (searchTimer != null && typeof globalThis.clearTimeout === 'function') clearTimeout(searchTimer);
    if (typeof globalThis.setTimeout === 'function') {
      searchTimer = setTimeout(() => fetchDramas().catch(setError), 250);
    } else {
      fetchDramas().catch(setError);
    }
  });
  $('#dash-drama-status').addEventListener('change', (e) => {
    state.dramaStatus = e.target.value;
    state.dramaOffset = 0;
    fetchDramas().catch(setError);
  });
  $('#dash-drama-sort').addEventListener('change', (e) => {
    state.dramaSort = e.target.value;
    state.dramaOffset = 0;
    fetchDramas().catch(setError);
  });
  $('#dash-drama-dir').addEventListener('change', (e) => {
    state.dramaDir = e.target.value;
    state.dramaOffset = 0;
    fetchDramas().catch(setError);
  });
  $('#dash-dramas-prev').addEventListener('click', () => {
    state.dramaOffset = Math.max(0, state.dramaOffset - DRAMAS_PAGE_SIZE);
    fetchDramas().catch(setError);
  });
  $('#dash-dramas-next').addEventListener('click', () => {
    state.dramaOffset += DRAMAS_PAGE_SIZE;
    fetchDramas().catch(setError);
  });
  $('#dash-ep-back').addEventListener('click', () => {
    state.selectedDramaId = null;
    state.episodesData = null;
    hide($('#dash-episodes-view'));
    show($('#dash-dramas-list-view'));
    if (!state.dramasPage) fetchDramas().catch(setError);
  });
  $('#dash-export-dramas').addEventListener('click', exportDramasCsv);
  $('#dash-export-episodes').addEventListener('click', exportEpisodesCsv);

  $('#dash-sys-hours').addEventListener('change', (e) => {
    state.sysHours = Number(e.target.value) || 24;
    fetchSystem().then(stampUpdated).catch(setError);
  });
  $('#dash-run-probe').addEventListener('click', () => runLiveProbe({ reloadSystem: true }));

  for (const pill of document.querySelectorAll('#dash-lat-source-filter .dash-pill')) {
    pill.addEventListener('click', () => {
      state.latSourceFilter = pill.dataset.source;
      for (const p of document.querySelectorAll('#dash-lat-source-filter .dash-pill')) {
        p.setAttribute('aria-pressed', String(p === pill));
      }
      renderSystem();
    });
  }
}
