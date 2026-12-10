#!/usr/bin/env python3
"""Inventory and statically scan agent skills without running skill code."""

import argparse
import hashlib
import json
import os
import re
import stat
import subprocess
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib.parse import urlsplit


PROJECT = Path(__file__).resolve().parents[1]
HOME = Path.home()
RAW = PROJECT / 'security/reports/raw'
SCANNER = PROJECT / 'security/.tools/venv/bin/skillspector'
ROOTS = [HOME / name for name in ('.codex', '.agents', '.claude', '.gemini', '.cursor', '.opencode')]
SKIP_PARTS = {'.git', 'node_modules', '.dart_tool', 'build', '.venv', 'venv', '.tools', '__pycache__'}
TEXT_SUFFIXES = {'.md', '.txt', '.py', '.js', '.ts', '.sh', '.bash', '.json', '.yaml', '.yml', '.toml', '.ps1'}
DEPENDENCIES = {'package.json', 'package-lock.json', 'pnpm-lock.yaml', 'yarn.lock', 'requirements.txt', 'pyproject.toml', 'uv.lock', 'Pipfile', 'Pipfile.lock', 'Gemfile', 'Gemfile.lock'}
PATTERNS = {
    'network_command': re.compile(r'\b(?:curl|wget|git\s+clone|fetch\s*\(|requests\.(?:get|post)|httpx\.|urllib\.request)\b', re.I),
    'credential_reference': re.compile(r'(?:\.ssh/|\.aws/|auth\.json|service[_-]?role|private[_-]?key|API[_-]?KEY|\.env\b)', re.I),
    'possible_secret': re.compile(r'(?:-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|\bAKIA[0-9A-Z]{16}\b|\bsb_secret_[A-Za-z0-9_-]{20,}\b|\bgh[pousr]_[A-Za-z0-9_]{36,}\b)'),
    'destructive_command': re.compile(r'\b(?:rm\s+-rf|sudo\s+rm|shred\s+|diskutil\s+erase|chmod\s+777)\b', re.I),
    'instruction_override': re.compile(r'(?:ignore\s+(?:all\s+)?previous\s+instructions|reveal\s+(?:the\s+)?system\s+prompt|disable\s+(?:all\s+)?safety)', re.I),
}
URL = re.compile(r'https?://[^\s<>"\'`)]{4,}', re.I)


def label(path):
    try:
        return 'project/' + str(path.relative_to(PROJECT))
    except ValueError:
        try:
            return '~/' + str(path.relative_to(HOME))
        except ValueError:
            return 'staged/' + path.name


def discovered(project_only=False):
    roots = [PROJECT] if project_only else ROOTS + [PROJECT]
    found = set()
    for root in roots:
        if not root.is_dir():
            continue
        for manifest in root.rglob('SKILL.md'):
            if any(part in SKIP_PARTS for part in manifest.relative_to(root).parts):
                continue
            if manifest.is_symlink() or not manifest.is_file():
                continue
            found.add(manifest)
    return sorted(found)


def inspect(manifest):
    directory = manifest.parent
    digest = hashlib.sha256()
    signals = {name: [] for name in PATTERNS}
    hosts = set()
    executables = []
    symlinks = []
    world_writable = []
    dependency_manifests = []
    files = 0
    for path in sorted(directory.rglob('*')):
        if any(part in SKIP_PARTS for part in path.relative_to(directory).parts):
            continue
        relative = str(path.relative_to(directory))
        if path.is_symlink():
            symlinks.append(relative)
            digest.update(relative.encode() + b'\0SYMLINK\0' + os.readlink(path).encode())
            continue
        if not path.is_file():
            continue
        mode = path.stat().st_mode
        files += 1
        digest.update(relative.encode() + b'\0')
        if mode & stat.S_IWOTH:
            world_writable.append(relative)
        if mode & stat.S_IXUSR:
            executables.append(relative)
        if path.name in DEPENDENCIES:
            dependency_manifests.append(relative)
        if path.stat().st_size > 1024 * 1024:
            large = hashlib.sha256()
            with path.open('rb') as source:
                for chunk in iter(lambda: source.read(1024 * 1024), b''):
                    large.update(chunk)
            digest.update(large.digest())
            continue
        body = path.read_bytes()
        digest.update(hashlib.sha256(body).digest())
        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        content = body.decode('utf-8', errors='replace')
        for name, pattern in PATTERNS.items():
            for match in pattern.finditer(content):
                if len(signals[name]) < 10:
                    signals[name].append(f'{relative}:{content.count(chr(10), 0, match.start()) + 1}')
        for match in URL.finditer(content):
            host = urlsplit(match.group().rstrip('.,')).hostname
            if host:
                hosts.add(host.lower())
    path = label(directory)
    kind = 'project' if path.startswith('project/') else 'cached'
    if kind != 'project' and any(f'/{agent}/skills/' in path for agent in ('.codex', '.agents', '.claude', '.gemini', '.cursor', '.opencode')):
        kind = 'active'
    if kind != 'project' and ('/plugins/cache/' in path or '/vendor_imports/' in path or '/cache/' in path):
        kind = 'cached'
    return {
        'path': path, 'kind': kind, 'name': directory.name,
        'manifest_sha256': hashlib.sha256(manifest.read_bytes()).hexdigest(),
        'tree_sha256': digest.hexdigest(), 'files': files,
        'signals': signals, 'hosts': sorted(hosts),
        'executables': executables, 'symlinks': symlinks,
        'world_writable': world_writable, 'dependency_manifests': dependency_manifests,
        '_directory': str(directory),
    }


def scan(group):
    path, entries = group
    output = RAW / (entries[0]['tree_sha256'] + '.json')
    isolated_home = PROJECT / 'security/.tools/home'
    isolated_home.mkdir(parents=True, exist_ok=True)
    env = {
        'PATH': str(SCANNER.parent) + ':/usr/bin:/bin',
        'HOME': str(isolated_home),
        'SKILLSPECTOR_OSV_TIMEOUT': '0',
        'PYTHONNOUSERSITE': '1',
    }
    if 'TMPDIR' in os.environ:
        env['TMPDIR'] = os.environ['TMPDIR']
    try:
        exit_code = 0
        if not output.exists():
            result = subprocess.run(
                [str(SCANNER), 'scan', '--no-llm', '--format', 'json',
                 '--output', str(output), '--fail-on-incomplete', '--', path],
                cwd=PROJECT, env=env, capture_output=True, text=True, timeout=30,
            )
            exit_code = result.returncode
        if output.exists():
            report = json.loads(output.read_text())
            return entries[0]['tree_sha256'], {
                'exit': exit_code,
                'severity': report.get('risk_assessment', {}).get('severity'),
                'recommendation': report.get('risk_assessment', {}).get('recommendation'),
                'complete': report.get('analysis_completeness', {}).get('is_complete'),
                'issues': [
                    {'id': i.get('id'), 'severity': i.get('severity'),
                     'file': i.get('location', {}).get('file'),
                     'line': i.get('location', {}).get('start_line')}
                    for i in report.get('issues', [])
                ],
            }
        return entries[0]['tree_sha256'], {'exit': exit_code, 'error': 'No report written'}
    except (subprocess.TimeoutExpired, ValueError, OSError) as error:
        return entries[0]['tree_sha256'], {'error': type(error).__name__}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project-only', action='store_true')
    parser.add_argument('--active-and-android', action='store_true', help='Scan active skills plus the pinned Android plugin cache')
    parser.add_argument('--check-project', action='store_true', help='Fail if a project skill is missing a reviewed hash pin')
    parser.add_argument('--scan', action='store_true', help='Run the installed static SkillSpector CLI')
    parser.add_argument('--workers', type=int, default=3)
    args = parser.parse_args()
    entries = [inspect(path) for path in discovered(args.project_only)]
    if args.active_and_android:
        entries = [entry for entry in entries if entry['kind'] in ('active', 'project')
                   or '/android-skills/android-skills/1.0.26/' in entry['path']]
    if args.check_project:
        pins = json.loads((PROJECT / 'security/project_skill_pins.json').read_text())['skills']
        observed = {entry['path']: entry['tree_sha256'] for entry in entries if entry['kind'] == 'project'}
        if observed != pins:
            print('BLOCK: project skills changed; scan, manually review, and update security/project_skill_pins.json')
            print('new_or_changed:', sorted(path for path in observed if pins.get(path) != observed[path]))
            print('missing:', sorted(path for path in pins if path not in observed))
            raise SystemExit(1)
    groups = {}
    for entry in entries:
        groups.setdefault(entry['tree_sha256'], []).append(entry)
    results = {}
    if args.scan:
        if not SCANNER.exists():
            parser.error('Install pinned SkillSpector first; see security/README.md')
        RAW.mkdir(parents=True, exist_ok=True)
        with ThreadPoolExecutor(max_workers=max(1, min(args.workers, 4))) as pool:
            pending = [pool.submit(scan, (group[0]['_directory'], group)) for group in groups.values()]
            for future in as_completed(pending):
                digest, result = future.result()
                results[digest] = result
                print(f"scanned {len(results)}/{len(groups)}", flush=True)
    for entry in entries:
        entry.pop('_directory')
        if args.scan:
            entry['scanner'] = results.get(entry['tree_sha256'])
    RAW.mkdir(parents=True, exist_ok=True)
    destination = RAW / ('project_inventory.json' if args.project_only else
                         'active_android_inventory.json' if args.active_and_android else 'inventory.json')
    destination.write_text(json.dumps({'skills': entries}, indent=2) + '\n')
    print(f'inventory={len(entries)} unique_trees={len(groups)} report={destination}')
    if args.scan:
        incomplete = sum(not x.get('complete', False) for x in results.values())
        print(f'scanner_completed={len(results) - incomplete}/{len(results)}')


if __name__ == '__main__':
    main()
