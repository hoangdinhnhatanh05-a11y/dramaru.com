// Local preview of web/dist (production is served by Caddy, see
// deploy/Caddyfile). Behaves like Caddy's file_server: /vip -> /vip/, index.html, 404.html, byte
// ranges for video. Also serves web/demo-media/ at /demo-media/ (node scripts/demo.mjs media).
//
//   node serve.mjs [port]      default 8080, listens on 127.0.0.1
//   HOST=<Mac LAN IP> node serve.mjs 8081   preview from a physical test phone

import { createReadStream, statSync } from 'node:fs';
import { createServer } from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const WEB = path.dirname(fileURLToPath(import.meta.url));
const DIST = path.join(WEB, 'dist');
const DEMO = path.join(WEB, 'demo-media');
const PORT = Number(process.argv[2]) || 8080;
const HOST = process.env.HOST || '127.0.0.1';
const TYPES = {
  '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json', '.png': 'image/png', '.jpg': 'image/jpeg', '.svg': 'image/svg+xml',
  '.txt': 'text/plain; charset=utf-8', '.xml': 'application/xml', '.mp4': 'video/mp4',
};

const stat = (p) => statSync(p, { throwIfNoEntry: false });

function send(req, res, status, file) {
  const size = stat(file).size;
  const headers = {
    'Content-Type': TYPES[path.extname(file)] ?? 'application/octet-stream',
    'Cache-Control': 'no-cache',
    'X-Content-Type-Options': 'nosniff',
    'Accept-Ranges': 'bytes',
  };
  // "bytes=start-end": video players seek with it
  const range = status === 200 && /^bytes=(\d*)-(\d*)$/.exec(req.headers.range ?? '');
  if (range && (range[1] || range[2])) {
    const start = range[1] ? Number(range[1]) : Math.max(0, size - Number(range[2]));
    const end = range[1] && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
    if (start > end || start >= size) {
      res.writeHead(416, { 'Content-Range': `bytes */${size}` });
      return res.end();
    }
    res.writeHead(206, { ...headers, 'Content-Range': `bytes ${start}-${end}/${size}`, 'Content-Length': end - start + 1 });
    return createReadStream(file, { start, end }).pipe(res);
  }
  res.writeHead(status, { ...headers, 'Content-Length': size });
  return createReadStream(file).pipe(res);
}

// a path inside root, or null for anything that escapes it (../, encoded ../, absolute paths)
function inside(root, pathname) {
  const target = path.resolve(root, `.${path.posix.normalize(pathname)}`);
  return target === root || target.startsWith(root + path.sep) ? target : null;
}

createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  let pathname;
  try {
    pathname = decodeURIComponent(url.pathname);
  } catch {
    pathname = '/';
  }
  const notFound = () => send(req, res, 404, path.join(DIST, /^\/doc(\/|$)/.test(pathname) ? 'doc/404.html' : '404.html'));

  if (pathname.startsWith('/demo-media/')) {
    const file = inside(DEMO, pathname.slice('/demo-media'.length));
    return file && stat(file)?.isFile() ? send(req, res, 200, file) : notFound();
  }
  const target = inside(DIST, pathname);
  if (!target) return notFound();
  if (stat(target)?.isDirectory()) {
    if (!pathname.endsWith('/')) {
      res.writeHead(308, { Location: `${url.pathname}/${url.search}` });
      return res.end();
    }
    const index = path.join(target, 'index.html');
    if (stat(index)?.isFile()) return send(req, res, 200, index);
  } else if (stat(target)?.isFile()) {
    return send(req, res, 200, target);
  }
  return notFound();
}).listen(PORT, HOST, () => console.log(`web/dist on http://${HOST}:${PORT}`));
