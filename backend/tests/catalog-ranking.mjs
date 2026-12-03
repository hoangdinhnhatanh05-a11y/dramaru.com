import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

// Uses only this project's named local Docker database, never a remote URL.
execFileSync('docker', ['exec', '-i', 'supabase_db_phim-ngan-ai', 'psql',
  '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'], {
  input: readFileSync(new URL('./catalog-ranking.sql', import.meta.url)),
  stdio: ['pipe', 'inherit', 'inherit'],
});
