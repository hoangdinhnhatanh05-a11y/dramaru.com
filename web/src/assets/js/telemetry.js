// Lightweight, privacy-safe batched telemetry for web RPC latency, video startup/rebuffer/errors,
// and anonymous guest watch duration. Never stores PII, never blocks UI, never throws.
// Sends up to 20 allowlisted events per call to public.record_client_metrics().

const MAX_BATCH = 20;
const MAX_QUEUE = 60;
const FLUSH_DELAY_MS = 15000;
const MAX_DURATION_MS = 120000;
const MAX_WATCH_CHUNK = 60;

export function perfNow() {
  return typeof globalThis.performance?.now === 'function' ? globalThis.performance.now() : Date.now();
}

export function createTelemetry({
  enabled = () => false,
  send = () => Promise.resolve(),
  schedule = (fn, ms) => (typeof globalThis.setTimeout === 'function' ? globalThis.setTimeout(fn, ms) : null),
  cancel = (id) => { if (id != null && typeof globalThis.clearTimeout === 'function') globalThis.clearTimeout(id); },
  flushDelayMs = FLUSH_DELAY_MS,
} = {}) {
  const queue = [];
  const guestWatch = new Map();
  let timer = null;
  let sending = false;

  function arm() {
    if (timer != null) return;
    timer = schedule(() => {
      timer = null;
      flush();
    }, flushDelayMs);
  }

  function push(event) {
    if (!enabled()) return;
    if (queue.length >= MAX_QUEUE) queue.shift();
    queue.push(event);
    if (queue.length >= MAX_BATCH) flush();
    else arm();
  }

  function recordRpcMetric(name, durationMs, isError = false) {
    if (!name || typeof name !== 'string') return;
    if (name.startsWith('admin_') || name === 'record_client_metrics') return;
    const ms = Math.max(0, Math.min(MAX_DURATION_MS, Math.round(Number(durationMs) || 0)));
    push({ source: 'web_rpc', name, duration_ms: ms, is_error: Boolean(isError) });
  }

  function recordVideoMetric(name, durationMs = 0, isError = false) {
    if (!name || typeof name !== 'string') return;
    const ms = Math.max(0, Math.min(MAX_DURATION_MS, Math.round(Number(durationMs) || 0)));
    push({ source: 'web_video', name, duration_ms: ms, is_error: Boolean(isError) });
  }

  function recordGuestWatch(episodeId, seconds) {
    if (!enabled() || !episodeId || typeof episodeId !== 'string') return;
    const whole = Math.floor(Number(seconds) || 0);
    if (whole <= 0) return;
    guestWatch.set(episodeId, Math.min(3600, (guestWatch.get(episodeId) ?? 0) + whole));
    arm();
  }

  function drainBatch() {
    const batch = queue.splice(0, MAX_BATCH);
    for (const [episodeId, total] of guestWatch.entries()) {
      if (batch.length >= MAX_BATCH) break;
      const chunk = Math.min(MAX_WATCH_CHUNK, total);
      if (chunk > 0) batch.push({ source: 'web_guest_watch', episode_id: episodeId, seconds: chunk });
      const left = total - chunk;
      if (left > 0) guestWatch.set(episodeId, left);
      else guestWatch.delete(episodeId);
    }
    return batch;
  }

  function flush({ force = false } = {}) {
    if (!enabled()) {
      queue.length = 0;
      guestWatch.clear();
      return;
    }
    if (sending && !force) return;
    if (timer != null) {
      cancel(timer);
      timer = null;
    }
    const batch = drainBatch();
    if (!batch.length) return;
    sending = true;
    try {
      Promise.resolve(send(batch))
        .catch(() => {})
        .finally(() => {
          sending = false;
          if (queue.length || guestWatch.size) arm();
        });
    } catch {
      sending = false;
    }
  }

  function pendingCount() {
    return queue.length + guestWatch.size;
  }

  return { recordRpcMetric, recordVideoMetric, recordGuestWatch, flush, pendingCount };
}

let boundCfg = null;
let boundSb = null;
let listenersWired = false;

const isEnabled = () => Boolean(
  boundCfg?.SUPABASE_URL
  && boundSb?.rpc
  && !String(globalThis.location?.pathname ?? '').startsWith('/admin'),
);

const shared = createTelemetry({
  enabled: isEnabled,
  send: (events) => boundSb.rpc('record_client_metrics', { p_events: events }).then(() => {}, () => {}),
});

export function initTelemetry(cfg, sb) {
  boundCfg = cfg;
  boundSb = sb;
  if (listenersWired || !isEnabled()) return;
  listenersWired = true;
  globalThis.document?.addEventListener?.('visibilitychange', () => {
    if (globalThis.document.hidden) shared.flush({ force: true });
  });
  globalThis.window?.addEventListener?.('pagehide', () => shared.flush({ force: true }));
}

export const recordRpcMetric = (name, durationMs, isError) => shared.recordRpcMetric(name, durationMs, isError);
export const recordVideoMetric = (name, durationMs, isError) => shared.recordVideoMetric(name, durationMs, isError);
export const recordGuestWatch = (episodeId, seconds) => shared.recordGuestWatch(episodeId, seconds);
export const flushMetrics = (opts) => shared.flush(opts);
