#!/usr/bin/env python3
"""Static pre-activation gate for one staged, locally downloaded skill."""

import json
import os
import subprocess
import sys
from pathlib import Path

from skill_audit import PATTERNS, PROJECT, SCANNER, inspect


def main():
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python3 security/skill_gate.py /path/to/staged-skill')
    staged = Path(sys.argv[1]).expanduser()
    if staged.is_symlink():
        raise SystemExit('BLOCK: staged skill directory is a symlink')
    directory = staged.resolve()
    manifest = directory / 'SKILL.md'
    if not manifest.is_file() or not SCANNER.is_file():
        raise SystemExit('A SKILL.md and the pinned SkillSpector installation are required')
    review = inspect(manifest)
    if review['symlinks'] or review['world_writable']:
        raise SystemExit('BLOCK: symlink or world-writable content requires manual investigation')
    home = PROJECT / 'security/.tools/home'
    home.mkdir(parents=True, exist_ok=True)
    env = {
        'PATH': str(SCANNER.parent) + ':/usr/bin:/bin',
        'HOME': str(home),
        'SKILLSPECTOR_OSV_TIMEOUT': '0',
        'PYTHONNOUSERSITE': '1',
    }
    if 'TMPDIR' in os.environ:
        env['TMPDIR'] = os.environ['TMPDIR']
    run = subprocess.run(
        [str(SCANNER), 'scan', '--no-llm', '--format', 'json',
         '--fail-on-incomplete', '--', str(directory)],
        cwd=PROJECT, env=env, capture_output=True, text=True, timeout=120,
    )
    try:
        result = json.loads(run.stdout)
    except json.JSONDecodeError:
        raise SystemExit(f'BLOCK: scanner failed (exit {run.returncode})')
    risk = result.get('risk_assessment', {})
    print('Skill:', review['name'])
    print('SHA-256:', review['tree_sha256'])
    print('Severity:', risk.get('severity'), 'Recommendation:', risk.get('recommendation'))
    print('Complete:', result.get('analysis_completeness', {}).get('is_complete'))
    print('External hosts:', ', '.join(review['hosts']) or 'none')
    print('Static signals:', ', '.join(name for name in PATTERNS if review['signals'][name]) or 'none')
    if (run.returncode != 0 or result.get('execution_successful') is not True
            or result.get('analysis_completeness', {}).get('is_complete') is not True
            or risk.get('recommendation') != 'SAFE'
            or review['signals']['instruction_override']
            or review['signals']['possible_secret']
            or (review['signals']['network_command'] and review['signals']['credential_reference'])):
        raise SystemExit('BLOCK: review the report manually; do not activate this skill')
    print('PASS: static gate only. Review the skill manually and pin its hash before activation.')


if __name__ == '__main__':
    main()
