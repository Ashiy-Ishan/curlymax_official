# Agent skill security

This project uses the [OWASP Agentic Skills Top 10](https://github.com/OWASP/www-project-agentic-skills-top-10) as a review checklist and [NVIDIA SkillSpector](https://github.com/NVIDIA/SkillSpector) as one static signal. The checked-in OWASP pages are pinned by Git blob SHA in `owasp-agentic-skills-top-10/SOURCE.json`. They are reference material, not executable instructions.

## Local scanner installation

The CLI is installed from the official PyPI release into `security/.tools/venv`, which is ignored by Git. Python 3.13 and `uv` are needed. The `skillspector.in` version and all 76 resolved dependencies are pinned with hashes in `skillspector.lock`.

```sh
uv python install 3.13
UV_CACHE_DIR=security/.tools/cache uv venv --python 3.13 security/.tools/venv
UV_CACHE_DIR=security/.tools/cache uv pip sync --python security/.tools/venv/bin/python --require-hashes security/skillspector.lock
security/.tools/venv/bin/skillspector --version
python3 security/verify_integrity.py
```

The lock contains hashes for available distributions, while `INTEGRITY.json` records the reviewed release wheel hash. A future update must change the pin deliberately, regenerate the lock, inspect the new package, and rerun the audit. Do not install the optional MCP server or enable paid LLM analysis for this workflow.

## Before activating a new skill

1. Download it to a staging directory outside an active skills folder, from a verified upstream commit or version. Do not execute any downloaded script.
2. Run `python3 security/skill_gate.py /path/to/staged-skill`. This reads the skill and invokes SkillSpector with `--no-llm`; no skill code is executed. It strips API credentials from the scanner subprocess environment and sets the OSV timeout to zero.
3. Manually inspect the manifest, scripts, references, dependency lock, file permissions, and external hosts. Resolve or document scanner findings and incomplete coverage. Record the upstream commit and the reviewed SHA-256 before activation.
4. Obtain explicit user approval before quarantine, deletion, disabling a skill, or changing permissions. A scanner warning does not authorize such actions.

`--no-llm` prevents file content being sent to a model. NVIDIA documents that dependency lookup can still contact OSV.dev even in this mode; this workflow sets its timeout to zero and the current sandbox denies shell network access. Outside this sandbox, use a network-denied execution environment if strict local-only scanning is required. Zero timeout can make dependency analysis incomplete, and that must block a new install rather than be ignored.

## Existing skills and development work

`python3 security/skill_audit.py` inventories user and project skill locations and records hashes, scripts, URL hosts, and suspicious text patterns. `python3 security/skill_audit.py --scan` additionally runs local static SkillSpector analysis of unique skill trees. Detailed reports are kept under ignored `security/reports/raw/` because they can include local paths and instruction excerpts. The sanitized findings are in `AGENT_SKILL_SECURITY_REPORT.md`.

Before relying on an installed Android skill or changing skill installations, run `python3 security/verify_integrity.py`. The pinned Android cache points to a clean checkout of the official [android/skills](https://github.com/android/skills) commit recorded in `INTEGRITY.json`. Existing Android skills remain in place. Before publishing app changes, run the existing `python3 scripts/secret_scan.py` in addition to ordinary app tests.

The project `AGENTS.md` applies these checks to future development, code generation, cleanup, dependency installation, and skill installation. It is an agent instruction, not an operating-system enforcement mechanism. Host-level sandbox and approval settings still control actual access.
