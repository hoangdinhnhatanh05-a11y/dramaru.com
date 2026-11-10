import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { createServer, request } from 'node:http';
import { createConnection } from 'node:net';
import { join } from 'node:path';

// Docker Desktop can ignore the bridge's default bind address. Set it explicitly
// on this project's container creation requests during `supabase start`.
export async function startSupabaseLoopback(cli, args, { cwd, env }, project) {
  const endpoint = (process.env.DOCKER_CONTEXT ? null : process.env.DOCKER_HOST) ||
    execFileSync('docker', ['context', 'inspect', '--format', '{{.Endpoints.docker.Host}}'], { encoding: 'utf8' }).trim();
  if (!endpoint.startsWith('unix:///')) throw new Error('The web DEMO requires a local Docker socket');
  const dockerSocket = endpoint.slice('unix://'.length);
  const folder = mkdtempSync('/tmp/dramaru-docker-');
  const socketPath = join(folder, 'api.sock');
  const upgraded = new Set();
  const server = createServer(async (incoming, outgoing) => {
    const headers = { ...incoming.headers };
    let body;
    try {
      if (incoming.method === 'POST' && new URL(incoming.url, 'http://docker').pathname.endsWith('/containers/create')) {
        const chunks = [];
        for await (const chunk of incoming) chunks.push(chunk);
        const config = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        if (config.Labels?.['com.supabase.cli.project'] === project) {
          for (const bindings of Object.values(config.HostConfig?.PortBindings ?? {})) {
            for (const binding of bindings) binding.HostIp = '127.0.0.1';
          }
        }
        body = JSON.stringify(config);
        delete headers['transfer-encoding'];
        headers['content-length'] = Buffer.byteLength(body);
      }
      const upstream = request({ socketPath: dockerSocket, path: incoming.url, method: incoming.method, headers }, (result) => {
        outgoing.writeHead(result.statusCode, result.headers);
        result.pipe(outgoing);
      });
      upstream.on('error', () => {
        if (!outgoing.headersSent) outgoing.writeHead(502);
        outgoing.end();
      });
      if (body === undefined) incoming.pipe(upstream);
      else upstream.end(body);
    } catch {
      outgoing.writeHead(400).end();
    }
  });
  server.on('upgrade', (incoming, socket, head) => {
    const upstream = createConnection(dockerSocket);
    upgraded.add(socket);
    socket.on('close', () => { upgraded.delete(socket); upstream.destroy(); });
    socket.on('error', () => upstream.destroy());
    upstream.on('error', () => socket.destroy());
    upstream.write(`${incoming.method} ${incoming.url} HTTP/${incoming.httpVersion}\r\n`);
    for (let i = 0; i < incoming.rawHeaders.length; i += 2) {
      upstream.write(`${incoming.rawHeaders[i]}: ${incoming.rawHeaders[i + 1]}\r\n`);
    }
    upstream.write('\r\n');
    upstream.write(head);
    upstream.pipe(socket).pipe(upstream);
  });

  try {
    await once(server.listen(socketPath), 'listening');
    const dockerEnv = { ...env, DOCKER_HOST: `unix://${socketPath}` };
    delete dockerEnv.DOCKER_CONTEXT;
    const child = spawn(cli, args, { cwd, env: dockerEnv, stdio: ['ignore', 'ignore', 'inherit'] });
    const [code] = await once(child, 'exit');
    if (code !== 0) throw new Error('Could not start the local Supabase stack');
  } finally {
    for (const socket of upgraded) socket.destroy();
    server.close();
    server.closeAllConnections();
    rmSync(folder, { recursive: true, force: true });
  }
}
