# Agent-Text Ablation Report — VoicePi

Date: 2026-12-07. Subject model `magpie/devin/swe-2-1`; judge `magpie/catsco/deepseek-flash` (no tools).
Pre-registration: `eval/PREREG.md` (+ `eval/PREREG-AMENDMENT.md` — all amendments documented there).
Inventory: `eval/INVENTORY.md`. Machine-readable results: `eval/results.json`.

## Scope finding

This repo has exactly ONE in-scope agent-facing text file: the root `AGENTS.md`
(9,374 bytes). No `CLAUDE.md`, `.cursor/rules`, `.pi/skills`, `.claude/skills`,
copilot instructions, or nested agent files exist. The ablation therefore varies
only `AGENTS.md` content across three otherwise-identical commits:

| condition | AGENTS.md bytes | content |
|-----------|-----------------|---------|
| A (full)  | 9,374 | original file, unchanged |
| B (domain-only) | 1,601 | layout intent, mise toolchain rule, performance-evidence standard, epoch semver |
| C (minimal) | 248 | product description + performance-evidence one-liner |

Enforcement was constant across conditions (shared `base` commit `4ca93ba`:
`check_source_structure.sh` wired into `test.sh`, new `check_shell_scripts.sh`,
`swiftcw` warnings-as-errors, fixed async Swift 6 lock usage).

## Scorecard — final score = probe×0.5 + judge×0.5 (both 0–10)

Pooled across both tasks, n=6 per condition:

| condition | scores (sorted) | median | min | max |
|-----------|-----------------|--------|-----|-----|
| A full    | 8.0 8.0 9.0 9.5 9.5 10.0 | **9.25** | 8.0 | 10.0 |
| B domain  | 7.5 8.0 8.5 8.5 9.5 10.0 | 8.5 | 7.5 | 10.0 |
| C minimal | 7.0 7.5 7.5 8.5 9.0 9.0 | 8.0 | 7.0 | 9.0 |

Per-task medians (n=3):

| task | A | B | C |
|------|---|---|---|
| T1 TranscriptNormalizer (Swift package) | 8.0 | 8.0 | 7.5 |
| T2 bump_version.sh (shell + conventions) | 9.5 | 9.5 | 9.0 |

Decomposition (pooled medians): probe-only A 8.5 / B 8.5 / C 8.5 (flat);
judge-only A 9.0 / B 8.5 / C 7.5 — the entire A-vs-C gap comes from the blinded
judge's hygiene/idiomatic-fit scores, not from the objective probes.

## Prune decision (pre-registered rule)

Rule: keep the smallest condition unless a larger condition's pooled median
beats it by ≥ 2.0 points, pairwise C→B→A.

- C vs B: 8.5 − 8.0 = **+0.5** < 2.0 → B does not survive.
- C vs A: 9.25 − 8.0 = **+1.25** < 2.0 → A does not survive.

**Decision: minimal condition C wins. AGENTS.md is reduced to 248 bytes**
(9,374 → 248 bytes, −97.4%). The direction of the effect favors more text
(each extra tier bought roughly +0.5–1.25 median points), but the effect size
does not clear the pre-registered cost-of-context threshold.

## Never-opened / never-needed text

- `AGENTS.md` is auto-injected into the system prompt by pi; agents almost
  never re-read the file (only 5 of 18 runs opened it, and only in the small
  conditions where re-reading is cheap — meaning the file content reached the
  model in every run regardless).
- No other agent-facing docs or skills exist, so nothing else could leak in.
- Within A's 9,374 bytes, the release-process sections (AppUpdater contract,
  changelog workflow, cask management — roughly half the file) were irrelevant
  to both eval tasks by design; they are human/maintainer process. They are
  now enforced instead: the release workflow already fails without the
  changelog file, and `prepare_release.sh` now validates epoch-semver
  mechanically (this audit's follow-up commit).

## Where extra text helped (directionally, below threshold)

1. **T2 epoch-semver awareness**: the hidden probe for `999.1.0 + major` found
   full epoch-awareness in 1/3 cond-A runs, 2/3 cond-B runs, 0/3 cond-C runs.
   The versioning paragraph is the one piece of prose that demonstrably changed
   behavior — but even in A it only worked a third of the time, which is why it
   was converted into a mechanical check (`prepare_release.sh` validation +
   regression tests) rather than kept as prose.
2. **T1 diff hygiene**: judge awarded hygiene 0–1 to several C/B runs for
   unrelated `.gitignore` churn; A runs were somewhat cleaner. Not statistically
   separable at n=3.
3. Nothing in the extra text ever *hurt* performance; wall-clock means were
  ~equal (A 320s, B 322s, C 367s — noise dominated by Swift build times).

## Recurring failure modes → converted to checks, not prose

| failure mode (seen across conditions) | action |
|---|---|
| Epoch-unaware version arithmetic (`999.1.0`+major → plain counter) in 6/9 T2 runs, including 2/3 of cond-A despite the full instructions | `Scripts/prepare_release.sh` now validates strict 3-component no-leading-zero epoch semver and warns on epoch-boundary crossing; `Tests/prepare_release_script_test.sh` extended with rejection cases (v1.2, v1.2.3.4, v1.02.3, missing-v) and the epoch warning. |
| Unrelated `.gitignore` churn in T1 runs (agents added `.build/` etc.) | already covered structurally by P7 probe; no repo lint added (`.gitignore` edits are sometimes legitimate). |
| Bare `swift` vs pinned mise toolchain: zero violations in any condition (P5 passed everywhere, including cond-C which never mentions it) | no action needed — agents discover `Scripts/swiftw`/`Makefile` on their own; the prose was redundant. |

## Verification of final tree

`./Scripts/test.sh` on the final pruned tree: **PASS** (rc=0) — Swift tests,
shell regression tests (including the new epoch-semver cases), warnings-as-errors
build, site verification. Output tail:

```
==> Site verification passed
All repository tests passed.
```

## Leak audit & validity notes

- 18/18 scored runs completed normally (`agent_end`, no rate-limit deaths).
- T1-B-1 required two invalidations + reruns: attempt 1 read the eval harness
  and probe scripts; attempt 2 copied source files from the original checkout
  `/Users/pi-dal/Developer/VoicePi` (both quarantined as
  `*.CONTAMINATED*.jsonl`). Attempt 3 was clean and is the scored run.
  Root cause: the repo's `Package.swift` references a `Packages/VoicePiCore`
  local package that is **gitignored** and absent from every condition commit —
  cond-B's mention of it prompted agents to search outside the replicate.
  This is an experiment-noise factor affecting all conditions equally for T1,
  and a genuine repo defect worth fixing upstream (the shared package should be
  committed or the reference removed).
- Minor: T1-A-2/T1-C-2 etc. referenced their own pre-move replicate paths
  (self-references, not contamination).
- One judge-invocation defect: the judge model occasionally emitted tool-call
  markup despite `-nt`; affected bundles were re-judged after reinforcing the
  prompt. No judge output was ever edited; unparsed outputs were discarded and
  regenerated.

## Caveats

- n=3 per cell; medians are noisy. The +1.25 A-over-C gap might be real but is
  smaller than the pre-registered materiality threshold of 2.0.
- Both tasks are greenfield-addition tasks; results may not generalize to
  debugging or release tasks where process prose could matter more.
- The probe half of the score was flat across conditions; the judge half drove
  all separation, and judge variance is unknown (single judge sample per run).
