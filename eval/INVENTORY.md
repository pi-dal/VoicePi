# Agent-Facing Text Inventory — VoicePi

## In-scope files

| File | Bytes | Notes |
|------|-------|-------|
| `AGENTS.md` | 9,374 | The ONLY in-scope agent-facing text in this repo. |

Discovery findings (searched: `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.cursorrules`,
`.cursor/rules/*`, `.github/copilot-instructions.md`, `.agents/skills`, `.claude/skills`,
`.pi/skills` — recursively): **none exist besides the root `AGENTS.md`.** This repo has no
skills, no cursor rules, no nested agent files. The condition experiment therefore ablates
`AGENTS.md` content only.

## Excluded files (listed with reason, not edited)

| File/dir | Reason out of scope |
|----------|---------------------|
| `README.md` (30,389 B) | End-user product documentation, not agent-facing rules; not referenced by AGENTS.md. |
| `CONTRIBUTING.md` (916 B) | Human contributor boilerplate (points at scripts); not an agent instruction. |
| `CHANGELOG.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md` | Project-meta files for humans on GitHub. |
| `docs/plans/**` (~1.7 MB) | Dated plans/reviews/evidence artifacts — explicitly out of scope. Referenced by AGENTS.md only as a location ("longer design notes belong here"). |
| `docs/changelogs/**` | Release-note artifacts consumed by the release workflow, not living spec docs. |
| `docs/superpowers/**` | Dated plan/spec artifacts for a single past feature (2026-04-06). |
| `docs/assets/**` | Images. |
| `site/**` | Product marketing website source. |
| `Sources/VoicePi/PromptLibrary/**` | Prompts shipped to end users at runtime — product payload, out of scope. |

## Per-claim classification of `AGENTS.md`

Legend: **[restates]** restates code/types (delete) · **[enforce]** mechanically enforceable
(enforcement added in `base` commit or already enforced) · **[keep]** irreducible judgment
call · **[process]** human-process prose that no agent check can catch but is only relevant
to maintainers doing releases/PRs (no effect on code-writing agents in the eval tasks).

### Section: Project Structure & Module Organization
1. Layers `App/Core/Adapters/UI/Support` responsibilities → **[enforce]** layer whitelist + root-file ban + resource roots already enforced by `Scripts/check_source_structure.sh` (was NOT wired into `test.sh` — wired in `base`); the *purpose* of each layer is a judgment call for ambiguous cases, keep one compressed line.
2. Bundle resources must stay at `Sources/VoicePi/` root → **[enforce]** same script checks `Info.plist`, `AppIcon.appiconset`, `PromptLibrary` presence.
3. Tests in `Tests/`, scripts in `Scripts/`, cask in separate repo, changelogs in `docs/changelogs/`, design notes in `docs/plans/` → **[restates]** directory layout visible by `ls`; the Plans/changelogs destinations are human-process only.

### Section: Build, Test, and Development Commands
4. Use mise-managed Swift 6.3 toolchain (`swiftw`/`swiftcw`), not system swift → **[keep→discoverable]** `.mise.toml` pins the toolchain and `Scripts/swiftw` exists; an agent reading Scripts/ discovers it. Weakly judgmental — probeable.
5. Command list (`test.sh`, `verify.sh`, `benchmark.sh`, `package.sh`, …) → **[restates]** `ls Scripts/` + `cat Makefile` exposes all of them.

### Section: Coding Style & Naming Conventions
6. Four-space indentation, UpperCamelCase/lowerCamelCase → **[restates]** visible in all existing code; no formatter configured.
7. ≤800 lines per Swift file → **[enforce]** `check_source_structure.sh` already enforces (now wired in `base`).
8. Shell scripts POSIX sh + `set -eu` → **[enforce]** new `Scripts/check_shell_scripts.sh` in `base`.
9. Shell regression tests use `*_test.sh` suffix → **[enforce]** same lint.
10. "No formatter or linter configured, keep diffs tidy" → **[restates/judgment]** uncheckable taste; delete.

### Section: Testing Guidelines
11. Swift tests use `Testing` framework `@Test`/`#expect`, files named `*Tests.swift` → **[restates]** visible in every existing test file.
12. Run test.sh before PR / verify.sh for bundling changes → **[process]** human PR process.
13–19. Benchmark pairing guidance, budget-vs-microbenchmark interpretation, "do not claim the whole app is faster" → **[keep]** this is a domain-specific epistemic rule about evidence standards, not discoverable from code. Largest *keep* candidate; compress.

### Section: Commit & Pull Request Guidelines
20. Conventional Commits prefixes → **[restates]** `git log` shows it. PR body guidance → **[process]**.

### Section: Release Versioning
21. Epoch semver `{epoch*1000+major}.minor.patch` → **[keep-ish]** genuinely non-obvious domain rule, BUT only matters for release tasks, and `Scripts/prepare_release.sh` partially encodes the tag contract. Compress to one line.
22–28. AppUpdater release contract (zip layout, asset naming, published-not-draft) → **[process/restates]** `Scripts/prepare_release.sh` + `.github/workflows/release.yml` already encode this mechanically; delete prose.
29–34. Release changelog workflow → **[enforce]** `.github/workflows/release.yml` fails if `docs/changelogs/v<version>.md` missing — already CI-enforced; delete prose.
35. Security tips (no secrets in repo) → **[process]** generic; delete.

### Summary
- The large majority of `AGENTS.md` is either restating what `ls`/`cat`/`git log` shows,
  already CI-enforced release process, or enforceable lint material (now enforced in `base`).
- Irreducible judgment calls worth testing in the ablation: (a) mise toolchain usage,
  (b) benchmark evidence standards, (c) layer-purpose intent, (d) epoch-semver scheme.
