import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

// Runs a deterministic offline recommendation simulation inside a rolled-back
// transaction on the named local Docker DB. Prints a single JSON object to stdout.
// Optional env RECO_WEIGHTS_OVERRIDE='{"random_every":30}' patches app_settings.reco_weights
// inside the rolled-back transaction for ablation testing.
const override = process.env.RECO_WEIGHTS_OVERRIDE || '{}';
JSON.parse(override);

// Remove dead-tuple bloat left by earlier rolled-back runs before timing.
execFileSync(
  'docker',
  [
    'exec', 'supabase_db_phim-ngan-ai',
    'psql', '-U', 'postgres', '-d', 'postgres',
    '-q', '-c', 'vacuum analyze',
  ],
  { stdio: ['ignore', 'ignore', 'inherit'] },
);

const out = execFileSync(
  'docker',
  [
    'exec', '-i', 'supabase_db_phim-ngan-ai',
    'psql', '-U', 'postgres', '-d', 'postgres',
    '-q', '-At', '-v', 'ON_ERROR_STOP=1',
    '-v', `reco_weights_override=${override}`,
  ],
  {
    input: readFileSync(new URL('./reco-eval.sql', import.meta.url)),
    encoding: 'utf8',
    stdio: ['pipe', 'pipe', 'inherit'],
  },
);

const line = out.trim().split('\n').filter(Boolean).at(-1);
JSON.parse(line);
process.stdout.write(`${line}\n`);
