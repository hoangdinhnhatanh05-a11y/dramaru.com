// Phát playlist HLS và phụ đề của tập phim lồng tiếng nhiều ngôn ngữ.
//
//   GET /functions/v1/hls/<episode_id>/master.m3u8?exp=..&sig=..
//       .../video.m3u8, .../audio-<lang>.m3u8, .../sub-<lang>.vtt (cùng exp, sig)
//
// Link (kèm chữ ký) do _video_meta() trong database cấp cho tập đã mở khoá; hàm này không
// cần JWT (trình phát video không gửi được header) nên verify_jwt = false trong config.toml.
// Kiểm chữ ký, dựng playlist và ký link CDN đều làm trong hàm SQL public.hls_playlist()
// (migration 20261202000100_multilang_hls.sql); ở đây chỉ chuyển request HTTP sang đó.
// CORS cho web do Kong thêm (plugin cors của route /functions/v1/), đừng thêm lần nữa:
// trình duyệt từ chối Access-Control-Allow-Origin bị lặp.

import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import { withEdgeTelemetry } from '../_shared/telemetry.ts';

const admin = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } },
);

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const FILE = /^(?:master|video|audio-[a-z0-9_-]{1,24})\.m3u8$|^sub-[a-z0-9_-]{1,24}\.vtt$/;
const SIG = /^[A-Za-z0-9_-]{20,64}$/;

const reply = (status: number, body: string | null, type = 'text/plain; charset=utf-8') =>
  new Response(body, {
    status,
    headers: {
      'Content-Type': type,
      // playlist chứa link đã ký, sống theo exp: không để proxy/CDN giữ lại
      'Cache-Control': 'private, no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });

Deno.serve(withEdgeTelemetry('hls', admin, async (req) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') return reply(405, 'METHOD_NOT_ALLOWED');

  const url = new URL(req.url);
  // runtime nhận /hls/<id>/<file> (Kong bỏ /functions/v1); lấy hai phần sau "hls"
  const parts = url.pathname.split('/').filter(Boolean);
  const at = parts.indexOf('hls');
  const [episode, file] = at >= 0 ? parts.slice(at + 1, at + 3) : [];
  const exp = Number(url.searchParams.get('exp'));
  const sig = url.searchParams.get('sig') ?? '';

  if (!episode || !file || parts.length !== at + 3 || !UUID.test(episode) || !FILE.test(file)) {
    return reply(404, 'NOT_FOUND');
  }
  if (!Number.isSafeInteger(exp) || !SIG.test(sig)) return reply(403, 'FORBIDDEN');

  const { data, error } = await admin.rpc('hls_playlist', {
    p_episode: episode,
    p_file: file,
    p_exp: exp,
    p_sig: sig,
  });
  if (error) {
    if (String(error.message).includes('HLS_FORBIDDEN')) return reply(403, 'FORBIDDEN');
    console.error('hls_playlist', error.message);
    return reply(500, 'ERROR');
  }
  if (typeof data !== 'string') return reply(404, 'NOT_FOUND');

  const type = file.endsWith('.vtt') ? 'text/vtt; charset=utf-8' : 'application/vnd.apple.mpegurl';
  return reply(200, req.method === 'HEAD' ? null : data, type);
}));
