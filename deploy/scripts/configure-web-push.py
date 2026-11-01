#!/usr/bin/env python3
"""Enable Web Push, preserving VAPID keys. Output contains the PUBLIC key only.
Run on the server after `docker compose build push-worker`.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


def main():
    env_file = Path(__file__).resolve().parent.parent / '.env'
    source = env_file.read_text()
    values = {}
    for line in source.splitlines():
        key, sep, value = line.partition('=')
        if sep:
            values[key.strip()] = value.strip().strip('\"\'')
    public = values.get('WEB_PUSH_PUBLIC_KEY', '')
    private = values.get('WEB_PUSH_PRIVATE_KEY', '')
    if bool(public) != bool(private):
        raise SystemExit('Incomplete VAPID key pair: restore the missing key from backup; do not rotate automatically.')
    if not public:
        result = subprocess.run([
            'docker', 'run', '--rm', '--network', 'none', '--entrypoint', 'node',
            'dramaru-web-push:20261101', '-e',
            "process.stdout.write(JSON.stringify(require('web-push').generateVAPIDKeys()))",
        ], check=True, capture_output=True, text=True)
        keys = json.loads(result.stdout)
        public, private = keys['publicKey'], keys['privateKey']
    if not re.fullmatch(r'[A-Za-z0-9_-]{87}', public) or not re.fullmatch(r'[A-Za-z0-9_-]{43}', private):
        raise SystemExit('Invalid VAPID key format. Existing secrets were not changed.')
    updates = {'WEB_PUSH_ENABLED': 'true', 'WEB_PUSH_PUBLIC_KEY': public,
               'WEB_PUSH_PRIVATE_KEY': private,
               'WEB_PUSH_SUBJECT': values.get('WEB_PUSH_SUBJECT') or 'mailto:aadcvietnam@yandex.ru'}
    kept = [line for line in source.splitlines() if line.partition('=')[0].strip() not in updates]
    with tempfile.NamedTemporaryFile(mode='w', dir=env_file.parent, delete=False) as temp:
        try:
            os.chmod(temp.name, 0o600)
            temp.write('\n'.join(kept) + '\n' + ''.join(f'{key}={value}\n' for key, value in updates.items()))
            temp.flush()
            os.fsync(temp.fileno())
            os.replace(temp.name, env_file)
        finally:
            Path(temp.name).unlink(missing_ok=True)
    print(public)


if __name__ == '__main__':
    main()
