// Live health & latency probe for the admin dashboard (/admin/).
// Protected by the same admin + MFA (aal2) rule as is_admin() and admin-upload.
// Measures PostgREST RPC, Postgres head query, GoTrue Auth health, and optional
// public CDN origin reachability, then saves samples into system_metric_hourly.

import { createClient } from 'npm:@supabase/supabase-js@2.45.4';

const supabaseUrl = (Deno.env.get('SUPABASE_URL') ?? '').replace(/\/+$/, '');
const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
const admin = createClient(
  supabaseUrl,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } },
);

const PROBE_TIMEOUT_MS = 5000;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': 'private, no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

function jwtClaims(jwt: string): Record<string, unknown> {
  const part = jwt.split('.')[1] ?? '';
  try {
    const b64 = part.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(part.length / 4) * 4, '=');
    return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))));
  } catch {
    return {};
  }
}

async function requireAdmin(req: Request) {
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
  if (!jwt) throw new HttpError(401, 'NOT_AUTHENTICATED');
  const { data: { user } } = await admin.auth.getUser(jwt);
  if (!user) throw new HttpError(401, 'NOT_AUTHENTICATED');
  const { data } = await admin.from('admin_users').select('user_id').eq('user_id', user.id).maybeSingle();
  if (!data) throw new HttpError(403, 'FORBIDDEN');
  if (jwtClaims(jwt).aal !== 'aal2') throw new HttpError(403, 'MFA_REQUIRED');
  return user;
}

// Anti-SSRF guard for operator-configured CDN URL before issuing HEAD probe.
function isSafePublicHttpsUrl(raw: string): URL | null {
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:') return null;
    if (url.username || url.password) return null;
    const host = url.hostname.toLowerCase();
    if (
      host === 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      host === '::1' ||
      host.startsWith('[') ||
      /^127\.|^10\.|^0\.|^169\.254\.|^192\.168\.|^172\.(1[6-9]|2\d|3[01])\./.test(host)
    ) {
      return null;
    }
    return url;
  } catch {
    return null;
  }
}

type ProbeResult = {
  id: string;
  label: string;
  ok: boolean;
  skipped?: boolean;
  latency_ms: number | null;
  status: number | null;
  detail: string;
};

async function runProbe(
  id: string,
  label: string,
  fn: () => Promise<{ ok: boolean; status?: number | null; detail: string }>,
): Promise<ProbeResult> {
  const started = performance.now();
  try {
    const res = await fn();
    return {
      id,
      label,
      ok: res.ok,
      latency_ms: Math.max(0, Math.round(performance.now() - started)),
      status: res.status ?? null,
      detail: res.detail,
    };
  } catch (err) {
    const isTimeout = err instanceof Error && (err.name === 'TimeoutError' || err.name === 'AbortError');
    return {
      id,
      label,
      ok: false,
      latency_ms: Math.max(0, Math.round(performance.now() - started)),
      status: null,
      detail: isTimeout ? `Quá thời gian (${PROBE_TIMEOUT_MS} ms)` : 'Lỗi kết nối',
    };
  }
}

async function probeCdn(): Promise<ProbeResult> {
  const { data } = await admin
    .from('app_settings')
    .select('value')
    .eq('key', 'cdn_base_url')
    .maybeSingle();
  const raw = typeof data?.value === 'string' ? data.value.trim() : '';
  if (!raw) {
    return {
      id: 'cdn_origin',
      label: 'Video CDN',
      ok: true,
      skipped: true,
      latency_ms: null,
      status: null,
      detail: 'Chưa cấu hình cdn_base_url',
    };
  }
  const safe = isSafePublicHttpsUrl(raw);
  if (!safe) {
    return {
      id: 'cdn_origin',
      label: 'Video CDN',
      ok: false,
      skipped: true,
      latency_ms: null,
      status: null,
      detail: 'URL CDN không phải HTTPS công khai',
    };
  }
  return await runProbe('cdn_origin', 'Video CDN', async () => {
    const res = await fetch(safe.origin + '/', {
      method: 'HEAD',
      redirect: 'manual',
      signal: AbortSignal.timeout(PROBE_TIMEOUT_MS),
    });
    // Signed CDN origins typically return 403/404 on bare root "/"; any < 500 proves edge reachability.
    const ok = res.status < 500;
    return { ok, status: res.status, detail: `${safe.host} · HTTP ${res.status}` };
  });
}

Deno.serve(async (req) => {
  if (req.method !== 'POST' && req.method !== 'GET') {
    return json({ error: 'METHOD_NOT_ALLOWED' }, 405);
  }
  const totalStart = performance.now();
  try {
    await requireAdmin(req);

    const probes = await Promise.all([
      runProbe('postgrest_rpc', 'PostgREST RPC (get_app_config)', async () => {
        const { error, status } = await admin.rpc('get_app_config').abortSignal(AbortSignal.timeout(PROBE_TIMEOUT_MS));
        if (error) return { ok: false, status, detail: error.code ?? error.message };
        return { ok: true, status, detail: `HTTP ${status}` };
      }),
      runProbe('db_head', 'Postgres query (dramas)', async () => {
        const { error, status, count } = await admin
          .from('dramas')
          .select('id', { count: 'exact', head: true })
          .abortSignal(AbortSignal.timeout(PROBE_TIMEOUT_MS));
        if (error) return { ok: false, status, detail: error.code ?? error.message };
        return { ok: true, status, detail: `${count ?? 0} phim · HTTP ${status}` };
      }),
      runProbe('auth_health', 'Auth (GoTrue /health)', async () => {
        const res = await fetch(`${supabaseUrl}/auth/v1/health`, {
          headers: anonKey ? { apikey: anonKey } : {},
          signal: AbortSignal.timeout(PROBE_TIMEOUT_MS),
        });
        return { ok: res.ok, status: res.status, detail: `HTTP ${res.status}` };
      }),
      probeCdn(),
    ]);

    const events = probes
      .filter((p) => !p.skipped && p.latency_ms !== null)
      .map((p) => ({
        source: 'probe',
        name: p.id,
        duration_ms: p.latency_ms,
        is_error: !p.ok,
      }));

    if (events.length > 0) {
      await admin.rpc('record_system_metrics_batch', { p_events: events }).then(
        () => {},
        () => {},
      );
    }

    const activeProbes = probes.filter((p) => !p.skipped);
    const allOk = activeProbes.every((p) => p.ok);

    return json({
      checked_at: new Date().toISOString(),
      overall: allOk ? 'ok' : 'degraded',
      edge_total_ms: Math.max(0, Math.round(performance.now() - totalStart)),
      probes,
    });
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    console.error('admin-health', e);
    return json({ error: (e as Error).message }, status);
  }
});
