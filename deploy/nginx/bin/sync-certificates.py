#!/usr/bin/env python3
"""Copy only verified certificate pairs to Nginx. Private keys never leave this host."""
from pathlib import Path
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
for name in ('dramaru.com', '45.81.33.78'):
    source = ROOT / 'certbot/conf/live' / name
    cert, key = source / 'fullchain.pem', source / 'privkey.pem'
    if not cert.exists() or not key.exists():
        raise SystemExit('Missing managed certificate: ' + name)
    subprocess.run(['openssl', 'x509', '-in', str(cert), '-checkend', '3600', '-noout'], check=True, stdout=subprocess.DEVNULL)
    names = [name] if name == '45.81.33.78' else ['dramaru.com', 'www.dramaru.com', 'api.dramaru.com']
    for subject in names:
        name_check = '-checkip' if name == '45.81.33.78' else '-checkhost'
        subprocess.run(['openssl', 'x509', '-in', str(cert), '-noout', name_check, subject], check=True, stdout=subprocess.DEVNULL)
    cert_public = subprocess.check_output(['openssl', 'x509', '-in', str(cert), '-pubkey', '-noout'])
    key_public = subprocess.check_output(['openssl', 'pkey', '-in', str(key), '-pubout'])
    if cert_public != key_public:
        raise SystemExit('Certificate key mismatch: ' + name)
    destination = ROOT / 'tls' / name
    destination.mkdir(parents=True, exist_ok=True)
    for src, filename, mode in ((cert, 'fullchain.pem', 0o644), (key, 'privkey.pem', 0o600)):
        with tempfile.NamedTemporaryFile(dir=destination, delete=False) as tmp:
            os.chmod(tmp.name, mode)
            tmp.write(src.read_bytes())
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name, destination / filename)
print('Verified certificates synchronized.')
