# CURLYmax agent skill security audit

**Date:** 2026-12-09  
**Scope:** User-level Codex, Claude, Gemini, and shared agent skills, their plugin caches, and project-local skills. Application runtime behavior was not changed by this audit.

## Inventory and method

- Discovered **719** `SKILL.md` installations/copies: **75 active**, **644 cached or staged**, **0 project-local**. There are **424 distinct skill trees** by content hash; duplicate copies are counted separately in the inventory.
- The installed [android/skills](https://github.com/android/skills) bundle contains **44** skills at clean commit `3b5552aefa4cdf0fe5996a002ff4dea7f0e14fe9` (plugin version `1.0.26`). None was removed or modified.
- Downloaded the [OWASP Agentic Skills Top 10](https://github.com/OWASP/www-project-agentic-skills-top-10) README, license, checklist, and AST01–AST10 pages. All **13** files match the official Git blob hashes in `owasp-agentic-skills-top-10/SOURCE.json`.
- Installed [NVIDIA SkillSpector](https://github.com/NVIDIA/SkillSpector) **2.13.8** from a hash-locked PyPI release into ignored `security/.tools/venv`; **76** resolved packages were installed. The CLI version and local integrity checks passed.
- Ran local static inspection of manifests and adjacent files for instruction overrides, executable scripts, credential access, outbound URLs, dependency manifests, symlinks, and world-writable files. SkillSpector was invoked with `--no-llm` and OSV timeout zero. No downloaded skill script was executed.

### Scanner coverage

The machine-readable per-skill reports are under ignored `security/reports/raw/` because they include local paths and snippets. SkillSpector attempted all **424** distinct trees: **312 complete**, **101 partial**, and **11 timed out** after 30 seconds. Among the **413** written reports it assigned **263 Low**, **85 Medium**, **31 High**, and **34 Critical** severities; recommendations were **243 SAFE**, **105 CAUTION**, and **65 DO_NOT_INSTALL**. These are scanner triage labels, not findings that 65 installed skills are malicious. Partial and timed-out reports remain unresolved; the new-skill gate blocks incomplete analysis.

## Findings

| Severity | Finding and evidence | Action/status |
| --- | --- | --- |
| **Critical** | A Firebase service-account private key was pasted earlier in this conversation. The current key's revocation could not be verified here. This is a credential-exposure risk outside the skill files (AST01/AST03). | Follow [Google Cloud's compromised credential response](https://docs.cloud.google.com/docs/security/compromised-credentials): revoke the disclosed key, issue a replacement only if needed, and store it only in server-side secrets. No key was copied into this report or the app. |
| **High** | The active `modern-web-guidance` skill instructs agents to run `npx -y modern-web-guidance@latest` and asks for network approval. This is mutable remote code, even though the skill also names a guide version (AST02/AST05/AST07). | Project `AGENTS.md` requires a reviewed, pinned source and narrow approval before such a command. The global skill was not changed. |
| **High** | The active Graphify skill includes shell snippets that interpolate `graphify-out/.graphify_python` into commands and then clean generated files. If that workspace file is tampered with, following the snippet can cross a trust boundary (AST03/AST05/AST06). A direct `graphify query` currently fails because its Python environment lacks `anyio`. | Do not execute the interpolated snippets without validating the file and command. The global skill was not changed or quarantined. |
| **Medium** | The official Android CLI skill documents `curl .../latest/.../install.sh | bash`. SkillSpector rates that skill **Critical**, while manual review identifies an unpinned remote installer rather than evidence of malicious content (AST02/AST05/AST07). | Preserve the skill; review and pin the installer before any future execution. The installer was not run. |
| **Medium** | The Android profiler bundle includes a polyglot Perfetto `trace_processor` script; the Play policy skill includes network-fetching scripts. These are expected for their tasks but are executable or outbound surfaces (AST03/AST05). | Use only for an authorized task, in a narrow sandbox, after checking the exact command. None was run during this audit. |
| **Medium** | A Gemini data-agent skill bundle contains Google Cloud Storage and BigQuery scripts. SkillSpector rated three complete trees Critical because they can call privileged cloud APIs or change cloud resources. Their described behavior matches their administrative purpose; no unauthorized invocation was observed (AST03/AST05). | Keep these skills inactive for CURLYmax work unless a specific cloud task requires them; review command scope and credentials before use. |
| **Medium** | The cached Sites starter has a package lock, 38 direct dependency declarations, and an explicit `install:ci` script. The worker starter has a shell build script. Neither was executed here (AST02/AST05). | Treat template installation/build scripts as code execution; review and pin the exact template and dependencies before use. |
| **Medium** | SkillSpector's standard static-only mode may still query OSV.dev with dependency coordinates. The pinned release has a large 76-package dependency set and no local OSV snapshot in this environment (AST02/AST06/AST08). | The audit uses `--no-llm`, zero OSV timeout, stripped scanner environment for new scans, and the shell network sandbox. Dependency vulnerability coverage can be incomplete and blocks new-skill activation. |
| **Medium** | User-level Claude and Codex hooks invoke Graphify on session/tool events; Ponytail hooks run local Node code on session/prompt events. These hooks execute outside this repository's `AGENTS.md` rules (AST03/AST06/AST09). | Hook commands contained no URL. The Ponytail transcript importer runs only on an explicit `/ponytail band import` command and writes a local ledger. No global hook was changed. |
| **Low** | Local static inventory found **0** world-writable files, **0** symlinks, and **0** candidate literal private-key or token patterns in the inventoried skill trees. It found **154** executable files across copies, **5** dependency manifest copies, and **461** distinct URL hosts, most in documentation or examples. | Continue review of executable and network-bearing skills; URL presence alone is not an outbound communication. |

Manual checks of scanner prompt-injection flags in cached browser-testing, source-driven-development, and receipts skills found quoted examples that explicitly warn agents **not** to obey injected instructions. The `webhook.site` URL in a cached Cloudflare reference is an example code snippet. These are false positives for malicious intent, not proof that every file in the cache is benign.

No unauthorized outbound call was observed: skill scripts were not executed, and the reviewed agent hooks contained no network endpoint. Static URL and command matches cannot establish whether a call would occur at runtime. Manual review prioritized active, high-severity, and command-bearing skills; it was not a line-by-line review of all 719 copies.

## OWASP AST01–AST10 control map

| Risk | Project control | Remaining gap |
| --- | --- | --- |
| AST01 Malicious skills | Stage and statically scan before activation; manual review. | Static analysis cannot prove behavior. |
| AST02 Supply chain compromise | Hash-locked scanner dependencies, pinned Android commit, OWASP document hashes. | Other global/cached skills lack verified upstream pins. |
| AST03 Over-privileged skills | Project instructions require task-specific access and no unrelated credential reads. | Agent platform permissions are outside this repo. |
| AST04 Insecure metadata | Scanner reviews manifests; new-skill gate rejects incomplete results. | No runtime metadata schema enforcement across all platforms. |
| AST05 Untrusted external instructions | Project rules keep skill/repository/page text below user/system instructions. | Remote references must still be reviewed when opened. |
| AST06 Weak isolation | Local scanner runs with no model analysis and no API credentials in its subprocess environment. | A repository instruction cannot replace OS sandbox or firewall enforcement. |
| AST07 Update drift | Integrity check fails on pinned Android commit or modified OWASP documents. | Other user-level skills may update independently. |
| AST08 Poor scanning | SkillSpector plus independent static inventory and targeted manual review. | Some SkillSpector reports are partial; no paid semantic analysis. |
| AST09 No governance | Project `AGENTS.md`, pre-activation gate, CI project-skill pin check, ignored raw reports. | No central organization-wide approval log. |
| AST10 Cross-platform reuse | Inventory separates active, cached, and project copies. | Duplicate platform copies can drift; review per platform. |

## Changes and verification

- Added project `AGENTS.md` security instructions, a strict new-skill gate, full inventory tool, pinned integrity manifest, and CI preflight in `scripts/test_all.py`.
- `python3 security/verify_integrity.py` passed for all 13 OWASP documents, Android checkout, and SkillSpector pin.
- `python3 security/test_skill_security.py` passed for instruction-override, credential/network, and symlink detection; the existing CI entry point now runs it.
- A benign staged fixture passed the gate; a fixture combining instruction override, credential reference, and outbound command was blocked. Neither fixture was activated.
- `graphify update .` completed. Its optional SQL parser is absent, so three SQL files were omitted from that graph; the file inventory and manual review did not rely on the graph for SQL coverage.
- Existing application code, Android skill files, global agent permissions, and installed skill contents were left unchanged. No quarantine was performed because no installed skill was confirmed malicious and the user requires approval first.

**Limits:** Static text patterns cannot prove that a network request occurred or that a skill will behave safely. Credential revocation, complete dependency CVE status, and all global agent runtime permissions were not independently verified. Scanner reports with partial coverage should remain open for manual review. The full Flutter and Android build/test suite was not rerun because this change only added agent-security tooling and CI preflight checks; app behavior was not edited in this task.
