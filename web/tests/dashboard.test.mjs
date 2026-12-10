// Unit tests for the Vietnamese Admin Dashboard (/admin/) and batched web telemetry.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';
import { createTelemetry } from '../src/assets/js/telemetry.js';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tick = async () => { for (let i = 0; i < 8; i++) await new Promise(setImmediate); };
const plain = (v) => JSON.parse(JSON.stringify(v));

const sampleOverview = (over = {}) => ({
  period_days: 30,
  generated_at: '2026-12-07T14:00:00Z',
  users: {
    total_registered: 1200,
    total_guests: 450,
    new_registered: 180,
    prev_new_registered: 120,
    dau: 95,
    dau_registered: 70,
    dau_guests: 25,
    wau_registered: 310,
    mau_registered: 680,
    active_vip: 44,
    total_coins_balance: 54000,
    checkins_period: 620,
    push_subscribers: { ios: 120, android: 210, web: 35 },
  },
  content: {
    published_dramas: 18,
    draft_dramas: 3,
    adult_dramas: 2,
    total_episodes: 640,
    plays_period: 9400,
    prev_plays_period: 8000,
    viewer_days_period: 2100,
    prev_viewer_days_period: 1800,
    unique_registered_viewers_period: 520,
    watch_seconds_period: 432000,
    prev_watch_seconds_period: 360000,
    registered_watch_seconds_period: 400000,
    guest_watch_seconds_period: 32000,
    completions_period: 5100,
    prev_completions_period: 4200,
    avg_completion_rate: 68.5,
    avg_watch_seconds_per_viewer: 769,
    all_time_plays: 42000,
    all_time_watch_seconds: 1900000,
  },
  revenue: {
    paid_kopecks_period: 1599000,
    prev_paid_kopecks_period: 1200000,
    paid_orders_period: 32,
    prev_paid_orders_period: 24,
    vip_kopecks_period: 1299000,
    coins_kopecks_period: 300000,
    all_time_paid_kopecks: 5500000,
    all_time_paid_orders: 112,
    conversion_orders: { created: 50, paid: 32, pending: 4, failed: 6, canceled: 6, refunded: 1, review: 1 },
    order_conversion_rate: 64.0,
    iap_period: { ios: 5, android: 9, dev: 0 },
    unlocks_period: 410,
    prev_unlocks_period: 320,
    coins_spent_period: 4100,
    coins_granted_period: 9500,
  },
  revenue_by_product: [
    { product_id: 'vip_month', title: 'ВИП на месяц', kind: 'vip', orders: 20, amount_kopecks: 998000 },
  ],
  operations: {
    reports_new: 3,
    reports_in_progress: 1,
    reports_resolved_period: 12,
    deletions_pending: 2,
    deletions_urgent: 1,
    deletions_done_period: 4,
    orders_review: 1,
    orders_pending_stale: 0,
    maintenance_enabled: true,
    rank_refreshed_at: '2026-12-07T13:55:00Z',
    cowatch_refreshed_at: '2026-12-07T12:00:00Z',
    email_outbox: { pending: 0, sending: 0, failed: 1, sent_24h: 12, avg_delivery_sec_24h: 2.4, oldest_pending_sec: null },
    mobile_push_jobs: { pending: 5, sending: 0, failed_24h: 2, sent_24h: 400, avg_delivery_sec_24h: 1.1, oldest_pending_sec: 12 },
    web_push_jobs: { pending: 0, sending: 0, failed_24h: 0, sent_24h: 40, avg_delivery_sec_24h: 0.9, oldest_pending_sec: null },
  },
  daily_series: [
    { day: '2026-12-05', plays: 300, viewers: 70, watch_seconds: 12000, completions: 140, new_users: 5, paid_kopecks: 49900, paid_orders: 1, unlocks: 12 },
    { day: '2026-12-06', plays: 420, viewers: 95, watch_seconds: 18500, completions: 210, new_users: 9, paid_kopecks: 99800, paid_orders: 2, unlocks: 20 },
    { day: '2026-12-07', plays: 510, viewers: 112, watch_seconds: 22000, completions: 255, new_users: 11, paid_kopecks: 149700, paid_orders: 3, unlocks: 28 },
  ],
  ...over,
});

const sampleDramas = (items = [
  {
    id: '11111111-1111-4111-8111-111111111111',
    title: '<script>alert(1)</script> Секрет миллиардера',
    is_published: true,
    age_rating: 16,
    free_episodes: 3,
    episode_price: 10,
    episode_count: 50,
    plays_period: 3200,
    plays_all_time: 15000,
    viewers_period: 780,
    unique_registered_viewers_period: 240,
    watch_seconds_period: 180000,
    watch_seconds_all_time: 640000,
    avg_watch_seconds_per_viewer: 750,
    completion_rate: 72.4,
    retention_viewers: 200,
    retention_retained: 110,
    retention_rate: 55.0,
    feed_shown: 500,
    feed_open: 90,
    feed_skip: 120,
    feed_ctr: 18.0,
    feed_skip_rate: 24.0,
    favorites_count: 88,
    unlocks_period: 140,
    coins_earned_period: 1260,
    open_reports: 2,
  },
]) => ({ period_days: 30, total: items.length, limit: 25, offset: 0, items });

const sampleEpisodes = () => ({
  period_days: 30,
  drama: {
    id: '11111111-1111-4111-8111-111111111111',
    title: 'Секрет миллиардера',
    is_published: true,
    free_episodes: 1,
    episode_price: 10,
    episode_count: 2,
    total_duration_seconds: 180,
    plays_all_time: 15000,
  },
  daily_series: [
    { day: '2026-12-06', plays: 120, viewers: 45, watch_seconds: 5400, completions: 70 },
    { day: '2026-12-07', plays: 150, viewers: 52, watch_seconds: 6900, completions: 88 },
  ],
  episodes: [
    {
      id: 'e1', episode_number: 1, title: 'Встреча', is_free: true, duration_seconds: 90,
      plays_period: 1000, plays_all_time: 5000, registered_viewers_period: 240, guest_viewers_period: 180,
      unique_registered_viewers_all_time: 900, watch_seconds_period: 68000, watch_seconds_all_time: 290000,
      avg_position_seconds: 78, avg_watch_pct: 86.7, completions_period: 190, completion_rate: 79.2,
      retention_vs_ep1: 100.0, unlocks_period: 0, unlocks_all_time: 0, open_reports: 0, total_reports: 0,
    },
    {
      id: 'e2', episode_number: 2, title: 'Контракт', is_free: false, duration_seconds: 90,
      plays_period: 420, plays_all_time: 2100, registered_viewers_period: 110, guest_viewers_period: 0,
      unique_registered_viewers_all_time: 400, watch_seconds_period: 31000, watch_seconds_all_time: 140000,
      avg_position_seconds: 72, avg_watch_pct: 80.0, completions_period: 80, completion_rate: 72.7,
      retention_vs_ep1: 42.0, unlocks_period: 65, unlocks_all_time: 310, open_reports: 1, total_reports: 2,
    },
  ],
});

const sampleSystem = (over = {}) => ({
  window_hours: 24,
  step_hours: 1,
  generated_at: '2026-12-07T14:00:00Z',
  database: {
    version: '17.6',
    size_bytes: 256 * 1024 * 1024,
    uptime_seconds: 172800,
    connections: { active: 3, idle: 12, idle_in_tx: 0, waiting: 0, total: 15, max_connections: 100 },
    longest_query_ms: 14,
    cache_hit_ratio: 99.42,
    xact_commit: 82000,
    xact_rollback: 12,
    rollback_ratio: 0.01,
    deadlocks: 0,
    temp_files: 0,
    temp_bytes: 0,
  },
  top_tables: [
    { table_name: 'episode_views', est_rows: 14200, dead_rows: 40, total_bytes: 8 * 1024 * 1024, seq_scan: 12, idx_scan: 4800, idx_ratio: 99.8, last_autovacuum: '2026-12-07T13:00:00Z' },
  ],
  slow_queries: { available: false, reason: 'NOT_INSTALLED', items: [] },
  latency_by_source: [
    { source: 'edge', total_count: 500, error_count: 2, error_rate: 0.4, avg_ms: 72.5, p50_ms: 58, p95_ms: 190, p99_ms: 340, max_ms: 480 },
    { source: 'web_rpc', total_count: 1400, error_count: 0, error_rate: 0, avg_ms: 48.2, p50_ms: 38, p95_ms: 145, p99_ms: 280, max_ms: 410 },
    { source: 'web_video', total_count: 320, error_count: 6, error_rate: 1.88, avg_ms: 680, p50_ms: 520, p95_ms: 1420, p99_ms: 2200, max_ms: 3100 },
  ],
  latency_summary: [
    { source: 'edge', name: 'hls', total_count: 450, error_count: 2, error_rate: 0.44, avg_ms: 69, p50_ms: 55, p95_ms: 185, p99_ms: 320, max_ms: 480 },
    { source: 'web_video', name: 'startup_hls', total_count: 280, error_count: 0, error_rate: 0, avg_ms: 710, p50_ms: 550, p95_ms: 1420, p99_ms: 2100, max_ms: 2900 },
  ],
  latency_series: [
    { bucket: '2026-12-07T12:00:00Z', total_count: 200, error_count: 0, avg_ms: 80, p50_ms: 60, p95_ms: 210, edge_p95_ms: 160, rpc_p95_ms: 120, video_p95_ms: 950, probe_p95_ms: 40 },
    { bucket: '2026-12-07T13:00:00Z', total_count: 310, error_count: 2, avg_ms: 95, p50_ms: 70, p95_ms: 290, edge_p95_ms: 190, rpc_p95_ms: 145, video_p95_ms: 1420, probe_p95_ms: 45 },
  ],
  workers: {
    email_outbox: { pending: 0, sending: 0, sent: 12, failed: 1, avg_sec: 2.4, p95_sec: 4.1, oldest_pending_sec: null },
    mobile_push: { pending: 5, sending: 0, sent: 400, failed: 2, avg_sec: 1.1, p95_sec: 2.8, oldest_pending_sec: 12 },
    web_push: { pending: 0, sending: 0, sent: 40, failed: 0, avg_sec: 0.9, p95_sec: 1.7, oldest_pending_sec: null },
    rank_refreshed_at: '2026-12-07T13:55:00Z',
    cowatch_refreshed_at: '-infinity',
  },
  ...over,
});

async function mountDashboard(handlers, { invoke } = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages/admin.html'), 'utf8')}</body></html>`);
  const calls = [];
  window.SITE_CONFIG = { SUPABASE_URL: 'http://localhost', SUPABASE_ANON_KEY: 'test' };
  window.supabase = {
    createClient: () => ({
      auth: { getSession: async () => ({ data: { session: null } }) },
      rpc: async (name, params) => {
        calls.push({ name, params });
        try {
          return { data: await handlers[name](params), error: null, status: 200 };
        } catch (err) {
          return { data: null, error: { message: err.message, code: err.code }, status: err.status ?? 403 };
        }
      },
      functions: {
        invoke: async (name, opts) => {
          calls.push({ name: `fn:${name}`, params: opts?.body });
          if (!invoke) return { data: null, error: { message: 'fail' } };
          try {
            return { data: await invoke(name, opts?.body), error: null };
          } catch (err) {
            return {
              data: null,
              error: { context: { status: err.status ?? 500, json: async () => ({ error: err.message }) } },
            };
          }
        },
      },
    }),
  };
  let now = 1000;
  const context = vm.createContext({
    window,
    document,
    Node: window.Node,
    console,
    URL,
    URLSearchParams,
    Intl,
    Date,
    performance: { now: () => (now += 35) },
    location: new URL('http://localhost/admin/'),
    localStorage: { getItem: () => null },
  });
  const modules = new Map();
  const load = (file) => {
    if (!modules.has(file)) {
      modules.set(file, new vm.SourceTextModule(readFileSync(file, 'utf8'), { context, identifier: file }));
    }
    return modules.get(file);
  };
  const entry = load(path.join(WEB, 'src/assets/js/admin-dashboard.js'));
  await entry.link((spec, ref) => load(path.resolve(path.dirname(ref.identifier), spec)));
  await entry.evaluate();
  const $ = (s) => document.querySelector(s);
  const click = async (node) => { node.dispatchEvent(new window.Event('click')); await tick(); };
  return { window, document, $, calls, click, exports: entry.namespace };
}

test('dashboard: renders Vietnamese KPIs, alerts with tab jumps, SVG trend chart, and safe text', async () => {
  const navigated = [];
  const p = await mountDashboard({
    admin_dashboard_overview: () => sampleOverview(),
    admin_dashboard_dramas: () => sampleDramas(),
    admin_dashboard_system: () => sampleSystem(),
  });
  p.exports.initDashboard({ onNavigateTab: (tab) => navigated.push(tab) });
  await p.exports.loadDashboard();

  assert.equal(p.$('#dash-error').hidden, true);
  assert.match(p.$('#dash-kpis').textContent, /120 giờ/);
  assert.match(p.$('#dash-kpis').textContent, /190 ms/);
  assert.equal(p.$('#dash-alerts').hidden, false);
  const reportAlert = [...p.$('#dash-alerts').querySelectorAll('button')].find((b) => /báo lỗi/.test(b.textContent));
  assert.ok(reportAlert);
  await p.click(reportAlert);
  assert.deepEqual(navigated, ['reports']);

  // Trend SVG chart renders bars and switches metric cleanly.
  assert.equal(p.$('#dash-trend-chart svg').querySelectorAll('rect.dash-bar').length, 3);
  const revPill = p.$('#dash-trend-metric [data-metric="paid_kopecks"]');
  await p.click(revPill);
  assert.equal(revPill.getAttribute('aria-pressed'), 'true');
  assert.match(p.$('#dash-trend-caption').textContent, /Doanh thu T-Kassa/);

  // XSS check: script tag in drama title must remain plain text, never a <script> node.
  assert.equal(p.$('#dash-dramas-body script'), null);
  assert.match(p.$('#dash-dramas-body').textContent, /<script>alert\(1\)<\/script>/);
});

test('dashboard: drills into episode detail with retention funnel and paywall styling', async () => {
  const p = await mountDashboard({
    admin_dashboard_overview: () => sampleOverview(),
    admin_dashboard_dramas: () => sampleDramas(),
    admin_dashboard_system: () => sampleSystem(),
    admin_dashboard_episodes: ({ p_drama_id, p_days }) => {
      assert.equal(p_drama_id, '11111111-1111-4111-8111-111111111111');
      assert.equal(p_days, 30);
      return sampleEpisodes();
    },
  });
  p.exports.initDashboard();
  await p.exports.loadDashboard();

  const epBtn = p.$('#dash-dramas-body .dash-link-btn');
  await p.click(epBtn);
  assert.equal(p.$('#dash-panel-content').hidden, false);
  assert.equal(p.$('#dash-episodes-view').hidden, false);
  assert.equal(p.$('#dash-dramas-list-view').hidden, true);
  assert.equal(p.$('#dash-ep-title').textContent, 'Секрет миллиардера');
  assert.equal(p.$('#dash-ep-funnel-chart').querySelectorAll('rect.dash-bar-accent').length, 1, 'free ep bar');
  assert.equal(p.$('#dash-ep-funnel-chart').querySelectorAll('rect.dash-bar-gold').length, 1, 'paid ep bar');
  assert.equal(p.$('#dash-episodes-body tr.dash-paywall-row') !== null, true);

  await p.click(p.$('#dash-ep-back'));
  assert.equal(p.$('#dash-episodes-view').hidden, true);
  assert.equal(p.$('#dash-dramas-list-view').hidden, false);
});

test('dashboard: system tab runs live probe, renders latency SVG, and degrades on unavailable pg_stat_statements', async () => {
  const p = await mountDashboard({
    admin_dashboard_overview: () => sampleOverview(),
    admin_dashboard_dramas: () => sampleDramas(),
    admin_dashboard_system: () => sampleSystem(),
  }, {
    invoke: () => ({
      checked_at: '2026-12-07T14:01:00Z',
      overall: 'ok',
      edge_total_ms: 48,
      probes: [
        { id: 'postgrest_rpc', label: 'PostgREST RPC', ok: true, latency_ms: 19, status: 200, detail: 'HTTP 200' },
        { id: 'cdn_origin', label: 'Video CDN', ok: true, skipped: true, latency_ms: null, status: null, detail: 'Chưa cấu hình' },
      ],
    }),
  });
  p.exports.initDashboard();
  await p.exports.loadDashboard();

  await p.click(p.$('.dash-subtab[data-dash-tab="system"]'));
  assert.equal(p.calls.some((c) => c.name === 'fn:admin-health'), true);
  assert.match(p.$('#dash-probe-overall').textContent, /Tất cả ổn định/);
  assert.match(p.$('#dash-probe-grid').textContent, /19 ms/);
  assert.ok(p.$('#dash-latency-chart svg path.dash-line-accent'));
  assert.match(p.$('#dash-slow-note').textContent, /pg_stat_statements chưa bật/);
  assert.match(p.$('#dash-reco-freshness').textContent, /Chưa chạy/, '-infinity formatted safely');

  // Filter latency table by video source only.
  await p.click(p.$('#dash-lat-source-filter [data-source="web_video"]'));
  assert.equal(p.$('#dash-latency-body').querySelectorAll('tr').length, 1);
  assert.match(p.$('#dash-latency-body').textContent, /startup_hls/);
});

test('dashboard: shows Vietnamese error on FORBIDDEN and handles failed live probe', async () => {
  const p = await mountDashboard({
    admin_dashboard_overview: () => { throw new Error('FORBIDDEN'); },
    admin_dashboard_dramas: () => { throw new Error('FORBIDDEN'); },
    admin_dashboard_system: () => { throw new Error('FORBIDDEN'); },
  }, {
    invoke: () => { throw Object.assign(new Error('FORBIDDEN'), { status: 403 }); },
  });
  p.exports.initDashboard();
  await p.exports.loadDashboard();
  assert.equal(p.$('#dash-error').hidden, false);
  assert.match(p.$('#dash-error').textContent, /Không có quyền truy cập/);

  await p.exports.runLiveProbe({ reloadSystem: false });
  assert.equal(p.$('#dash-probe-error').hidden, false);
  assert.match(p.$('#dash-probe-error').textContent, /không có quyền chạy admin-health/);
});

test('dashboard helpers: watch duration, delta, and CSV formula-injection neutralization', async () => {
  const p = await mountDashboard({});
  const { formatWatchTime, computeDelta, csvCell } = p.exports;
  assert.equal(formatWatchTime(0), '0 giây');
  assert.equal(formatWatchTime(125), '2 phút 5 giây');
  assert.equal(formatWatchTime(7380), '2 giờ 3 phút');
  assert.equal(computeDelta(150, 100).cls, 'up');
  assert.equal(computeDelta(50, 100).cls, 'down');
  assert.equal(csvCell('=SUM(A1:A2)'), `"'=SUM(A1:A2)"`);
  assert.equal(csvCell('+cmd|" /C calc"'), `"'""+cmd|"" /C calc"""`.replace('""+', '+'));
  assert.equal(csvCell('Phim "Hot"'), '"Phim ""Hot"""');
});

test('telemetry: batches allowlisted events, drops admin RPCs, clamps duration, chunks guest watch', () => {
  const sent = [];
  let isOn = true;
  let scheduledFn = null;
  const t = createTelemetry({
    enabled: () => isOn,
    send: (batch) => { sent.push(plain(batch)); return Promise.resolve(); },
    schedule: (fn) => { scheduledFn = fn; return 1; },
    cancel: () => { scheduledFn = null; },
  });

  t.recordRpcMetric('admin_list_dramas', 20, false);
  t.recordRpcMetric('record_client_metrics', 10, false);
  assert.equal(t.pendingCount(), 0);

  t.recordRpcMetric('get_drama_list', 999999, false);
  t.recordVideoMetric('startup_hls', -5, true);
  t.recordGuestWatch('ep-1', 45);
  t.recordGuestWatch('ep-1', 35); // merged to 80 -> first flush sends 60, leaves 20
  assert.ok(scheduledFn);

  t.flush();
  assert.equal(sent.length, 1);
  assert.deepEqual(sent[0], [
    { source: 'web_rpc', name: 'get_drama_list', duration_ms: 120000, is_error: false },
    { source: 'web_video', name: 'startup_hls', duration_ms: 0, is_error: true },
    { source: 'web_guest_watch', episode_id: 'ep-1', seconds: 60 },
  ]);

  t.flush({ force: true });
  assert.deepEqual(sent[1], [
    { source: 'web_guest_watch', episode_id: 'ep-1', seconds: 20 },
  ]);

  // Disabled mode sends nothing.
  isOn = false;
  t.recordRpcMetric('get_drama_catalog', 50, false);
  t.recordGuestWatch('ep-2', 30);
  t.flush({ force: true });
  assert.equal(sent.length, 2);
});
