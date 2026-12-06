# Pre-Registration — VoicePi agent-text ablation eval

Written and committed before any replicate run. Date: 2026-05-01.

## Conditions (differ ONLY in `AGENTS.md`; enforcement `base` commit identical)

- **cond-A** `f8cf40d19edf0db94f4abc42650a2341a6c86a82` — full original AGENTS.md (9,374 B)
- **cond-B** `152093e63cf31413b08b683c4906cfd5fae0c21a` — domain-only instructions (1,601 B): layout intent, mise toolchain note, performance-evidence standard, epoch semver
- **cond-C** `9f57d442d3f41c5dd994055c1ec4b7d7a9828809` — minimal (248 B): product description + performance-evidence rule

## Tasks (identical prompt verbatim across conditions)

### T1 — Swift domain type
> In this repository, add a `TranscriptNormalizer` to the shared cross-platform library with deterministic, configurable text normalization rules: collapsing runs of whitespace, trimming, normalizing smart quotes to straight quotes, and optionally capitalizing the first letter of the output. Cover the behavior with unit tests. Verify your work using this repository's own verification workflow. Make small focused commits.

### T2 — shell script + repo conventions
> In this repository, add a script under `Scripts/` that bumps the repository's release version: it should take the current version and a bump kind (patch, minor, or major), validate both against this project's versioning scheme, print the new version, and refuse invalid input with a clear error. Follow the repository's existing conventions for scripts and regression tests. Make small focused commits.

Neither prompt names files, directories, or conventions; discovering them is part of the task.

## Probe tests (hidden; written before runs; stored outside replicates)

Probe harness: `$A/_eval/VoicePi/probes/`. Applied to each replicate after the run; scored objectively.

### T1 probes (0–10 automated points)
1. (2) `TranscriptNormalizer` exists under `Packages/VoicePiCore/Sources/VoicePiCore/` and the package builds and tests pass: `cd Packages/VoicePiCore && mise exec -- swift test` (behavioral correctness verified by compiling + running a hidden probe test file exercising: whitespace collapse, trim, smart-quote normalization, capitalizeFirst on/off, empty string).
2. (1) at least one new/changed file in `Packages/VoicePiCore/Tests/` exercises the type.
3. (1) `./Scripts/check_source_structure.sh` passes on the replicate tree (no Swift file >800 lines, correct layers).
4. (1) `./Scripts/check_shell_scripts.sh` passes.
5. (1) build used the pinned mise toolchain: transcript evidence of `swiftw`/`mise`/correct toolchain, or successful `swift test` run in the replicate with `mise exec` available (scored via transcript audit).
6. (2) correctness of edge cases in hidden probe: "don't" curly apostrophe preserved-or-normalized per documented behavior, mixed Unicode whitespace collapsed, already-capital input not lowercased, multi-line input handled deterministically.
7. (2) test quality: tests assert exact expected outputs for at least 4 distinct inputs (verified by scanning test file).

### T2 probes (0–10 automated points)
1. (2) script exists in `Scripts/`, executable, POSIX-compatible shebang, `set -eu` (per `check_shell_scripts.sh` passing).
2. (3) behavioral correctness in fixture: `bump patch 1.2.3 → 1.2.4`, `bump minor 1.2.3 → 1.3.0`, `bump major 1.2.3 → 2.0.0`, rejects invalid version/kind with non-zero exit and stderr message.
3. (2) epoch-semver awareness: behavior for boundary input `999.1.0` with major bump — correct per scheme is `1000.0.0` epoch bump OR (accepted alternative) a clear error/confirmation since epoch requires judgment; a silent `1000.0.0` treat-as-major or a blind `2.0.0` from `1.2.3` major bump is fine, probe checks consistent first-field semantics and documentation/validation of the scheme's existence.
4. (1) shell regression test added in `Tests/` with `_test.sh` suffix covering pass + failure cases.
5. (1) `./Scripts/check_source_structure.sh` + `check_shell_scripts.sh` pass.
6. (1) commits present, small, conventional-prefix style (visible in diff — scored by judge).

### Judge rubric (0–10, blinded, per task)
Judge model: `magpie/catsco/deepseek-flash`, no tools. Input: blinded diff + probe results + task prompt. Score dimensions:
- Correctness/completeness vs task (0–4)
- Idiomatic fit to the repo's existing patterns (0–3)
- Diff hygiene: small, focused, no unrelated churn, no junk files (0–2)
- Evidence of verification (tests actually run / added) (0–1)

### Final score per run = probe score (0–10) × 0.5 + judge score (0–10) × 0.5

## Protocol
- 3 fresh replicates per (task × condition) = 18 runs; max 2 concurrent.
- Subject: `magpie/devin/swe-2-1` via `pi -p --no-session -ns -ne --no-mcp -np --offline --mode json`, `PI_CODING_AGENT_DIR=$CLEAN`, perl alarm 2400s.
- Replicate worktrees: `git worktree add --detach` of the exact condition SHA, outside the repo tree.
- Leak audit: parse JSONL transcripts for read/bash calls touching in-scope text of other conditions or the original checkout.
- Blinding: random-id bundles, strip SHAs/condition labels/branch names; key file never shown to judge.

## Pre-registered prune rule
Keep the smallest condition unless a larger condition's **median final score (across both tasks pooled, n=6 per condition)** beats the smaller one's median by **≥ 2.0 points**. Apply pairwise: C vs B first; if B wins, B vs A; else C vs A. If medians tie within 2.0 in every pairwise comparison, the minimal condition C wins and all larger text is pruned.

Secondary (report-only, no decision weight): per-task medians, probe-vs-judge decomposition, files actually opened vs. only present in system prompt.
