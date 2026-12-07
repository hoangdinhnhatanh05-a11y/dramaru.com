// Lightweight fire-and-forget latency & error counter for Edge Functions.
// Writes aggregated samples into public.system_metric_hourly (source = 'edge')
// via service_role RPC without adding response latency when waitUntil is present.

import type { SupabaseClient } from 'npm:@supabase/supabase-js@2.45.4';

type WaitUntilRuntime = {
  waitUntil?: (promise: Promise<unknown>) => void;
};

function scheduleBackground(task: Promise<unknown>) {
  const runtime = (globalThis as unknown as { EdgeRuntime?: WaitUntilRuntime }).EdgeRuntime;
  if (typeof runtime?.waitUntil === 'function') {
    try {
      runtime.waitUntil(task);
      return;
    } catch {
      // Fallback to detached promise if waitUntil is unavailable in this environment.
    }
  }
  task.catch(() => {});
}

export function reportEdgeMetric(
  admin: SupabaseClient,
  name: string,
  durationMs: number,
  isError: boolean,
) {
  const safeMs = Math.max(0, Math.min(600_000, Math.round(durationMs)));
  const task = Promise.resolve(
    admin.rpc('record_system_metric', {
      p_source: 'edge',
      p_name: name,
      p_duration_ms: safeMs,
      p_is_error: isError,
    }),
  ).then(
    () => {},
    () => {},
  );
  scheduleBackground(task);
}

export function withEdgeTelemetry(
  name: string,
  admin: SupabaseClient,
  handler: (req: Request) => Promise<Response> | Response,
): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    if (req.method === 'OPTIONS') return await handler(req);
    const started = performance.now();
    try {
      const response = await handler(req);
      reportEdgeMetric(admin, name, performance.now() - started, response.status >= 500);
      return response;
    } catch (err) {
      reportEdgeMetric(admin, name, performance.now() - started, true);
      throw err;
    }
  };
}
