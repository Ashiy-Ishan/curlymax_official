#!/usr/bin/env python3
"""Run the independent dashboard on a fixed local URL allowed by Supabase Auth."""
import argparse
import json
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root.parent / 'scripts'))
from client_config import load_public_config

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--device', default='web-server', help='web-server, macos, or a Flutter device ID')
args = parser.parse_args()
config = root / 'config.json'
if not config.exists():
    source = root.parent / 'config/live.json'
    if not source.exists():
        raise SystemExit('Create dashboard/config.json using config.example.json first.')
    try:
        live = json.loads(source.read_text())
        if not isinstance(live, dict):
            raise ValueError()
        config.write_text(json.dumps({k: live[k] for k in ['SUPABASE_URL','SUPABASE_PUBLISHABLE_KEY','SUPABASE_ANON_KEY','GOOGLE_WEB_CLIENT_ID'] if k in live}, indent=2)+'\n')
    except (OSError, ValueError, UnicodeError):
        raise SystemExit('Cannot read public config: use a valid JSON object.') from None
try:
    load_public_config(config, app=False)
except ValueError as error:
    raise SystemExit(str(error)) from None
try:
    subprocess.run(['flutter', 'pub', 'get'], cwd=root, check=True)
    command = ['flutter', 'run', '-d', args.device,
               '--dart-define-from-file=' + str(config)]
    if args.device == 'web-server':
        command += ['--web-hostname=localhost', '--web-port=7357']
        print('Open http://localhost:7357 when Flutter is ready. Keep this terminal running.', flush=True)
    subprocess.run(command, cwd=root, check=True)
except subprocess.CalledProcessError as error:
    raise SystemExit(error.returncode) from None
except KeyboardInterrupt:
    raise SystemExit(0) from None
