#!/usr/bin/env python3
"""Run once after Nginx serves the HTTP challenge path on port 80."""
from pathlib import Path
import subprocess
ROOT = Path(__file__).resolve().parent.parent
values = dict(line.split('=', 1) for line in (ROOT / '.env').read_text().splitlines()
              if '=' in line and not line.startswith('#'))
email = values.get('ACME_EMAIL', '').strip().strip('\"\'')
if not email or '@' not in email:
    raise SystemExit('Set ACME_EMAIL in /opt/stacks/nginx/.env')
base = ['docker', 'compose', '--profile', 'tools', 'run', '--rm', 'certbot',
        'certonly', '--webroot', '--webroot-path', '/var/www/acme',
        '--non-interactive', '--agree-tos', '--email', email, '--keep-until-expiring']
subprocess.run(base + ['--cert-name', 'dramaru.com', '-d', 'dramaru.com', '-d', 'www.dramaru.com', '-d', 'api.dramaru.com'], cwd=ROOT, check=True)
subprocess.run(base + ['--cert-name', '45.81.33.78', '--ip-address', '45.81.33.78',
                      '--preferred-profile', 'shortlived'], cwd=ROOT, check=True)
subprocess.run(['python3', str(ROOT / 'bin/sync-certificates.py')], check=True)
(ROOT / 'conf.d/dramaru-aliases-managed.conf').write_bytes((ROOT / 'templates/dramaru-aliases.conf').read_bytes())
subprocess.run(['docker', 'compose', 'exec', '-T', 'nginx', 'nginx', '-t'], cwd=ROOT, check=True)
subprocess.run(['docker', 'compose', 'exec', '-T', 'nginx', 'nginx', '-s', 'reload'], cwd=ROOT, check=True)
