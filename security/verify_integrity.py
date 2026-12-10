#!/usr/bin/env python3
"""Verify the local pinned security references without executing skill code."""

import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PINS = json.loads((ROOT / 'security/INTEGRITY.json').read_text())
OWASP = ROOT / 'security/owasp-agentic-skills-top-10'
ANDROID = Path.home() / '.codex/plugins/cache/android-skills/android-skills' / PINS['android_skills']['plugin_version']
errors = []


def git(*args):
    return subprocess.check_output(['git', *map(str, args)], text=True, stderr=subprocess.DEVNULL).strip()


manifest = json.loads((OWASP / 'SOURCE.json').read_text())
for name, pin in manifest['files'].items():
    file = OWASP / name
    if not file.is_file() or git('hash-object', file) != pin['git_blob_sha']:
        errors.append(f'OWASP document changed: {name}')
if ANDROID.is_dir():
    if git('-C', ANDROID, 'rev-parse', 'HEAD') != PINS['android_skills']['commit']:
        errors.append('Android skills commit changed')
    if git('-C', ANDROID, 'remote', 'get-url', 'origin') != PINS['android_skills']['source']:
        errors.append('Android skills origin changed')
    if git('-C', ANDROID, 'status', '--porcelain=v1'):
        errors.append('Android skills worktree changed')
else:
    print('Android plugin cache absent on this machine; local verification skipped')
lock = (ROOT / 'security/skillspector.lock').read_text()
if f"skillspector=={PINS['skillspector']['version']}" not in lock or PINS['skillspector']['wheel_sha256'] not in lock:
    errors.append('SkillSpector lock/version changed')
installed = ROOT / 'security/.tools/venv/lib/python3.13/site-packages'
if installed.is_dir():
    versions = list(installed.glob('skillspector-*.dist-info'))
    if len(versions) != 1 or versions[0].name != f"skillspector-{PINS['skillspector']['version']}.dist-info":
        errors.append('Installed SkillSpector version changed')
else:
    print('Local SkillSpector environment absent; installation verification skipped')
for error in errors:
    print('FAIL:', error)
print(f'OWASP documents verified: {len(manifest["files"])}')
if not errors:
    print('PASS: available pinned references match')
raise SystemExit(bool(errors))
