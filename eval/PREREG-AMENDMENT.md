# Pre-Run Amendment — 2026-12-07 (before any replicate run)

No replicate had run when these fixes were applied (the previous orchestrator
session was killed by backend rate limits before launching). Amending probe
mechanics does not change any scoring rule, threshold, or the prune rule in
`eval/PREREG.md`; it fixes implementation defects in the probe harness:

1. **probe_t1.sh / probe_t2.sh**: churn detection previously diffed against
   `HEAD`, which misses the agent's *committed* work (both task prompts demand
   commits). Now diffs against the shared `base` commit SHA
   `4ca93ba3b50be155280730f13ba97b210e579c21` and excludes `AGENTS.md` (which
   legitimately differs per condition).
2. **probe_t1.sh**: build log moved off shared `/tmp/probe-t1-build.log` to
   `$PROBE_TMP/...` (per-resume-notice leak/hygiene rule; another repo's audit
   previously clobbered shared /tmp files).
3. Removed three leftover scratch worktrees (`/private/tmp/vp-cond{ABC}`)
   created by the previous run; they were never used for scoring.

Scoring rules, point allocations, judge rubric, and prune rule are unchanged.

## Amendment 2 — 2026-12-07 (after first transcripts existed, before any scoring/judging)

`probe_t2.sh` P3 (epoch-semver boundary probe) had two mechanical defects
discovered when dry-running it on the first completed replicate:

1. It only invoked the script in `<kind> <version>` argument order, while P2
   tries both orders. Scripts written as `<version> <kind>` (as the task
   prompt's phrasing "take the current version and a bump kind" suggests)
   would be mis-scored. Fixed to try both orders, like P2.
2. It awarded full credit (2 pts) for bare output `1000.0.0` at the
   `999.1.0`+major boundary. But a plain integer counter produces exactly the
   same output, so that output cannot "distinguish the epoch boundary" as the
   pre-registration requires. Corrected to match the pre-registered intent:
   2 pts only when output mentions/acts on epoch semantics (warning, note, or
   deliberate refusal mentioning epoch); 1 pt for correct arithmetic to
   1000.0.0 without epoch commentary; 0 otherwise. This is stricter than the
   literal original probe and applies uniformly to all conditions.

No scoring weights, thresholds, or the prune rule changed. No replicate had
been probed, blinded, or judged before this fix.

## Amendment 3 — 2026-12-07 (harness validity check, no scoring impact)

`run_all.sh` rejected two completed transcripts as invalid: (1) a grep for
`"type":"agent_end"` with exact spacing missed the actual JSON spacing, and
(2) a substring grep for `429` matched token-count digits inside usage
statistics (e.g. total=...429...). Both caused needless re-runs of already
valid replicates. Fixed the validator; the transcripts of T1-A-1, T1-C-1,
T2-B-1 all end in a normal `agent_end` with `willRetry:false` and count as
valid runs. This affects only run bookkeeping, never scoring.

## Amendment 4 — 2026-12-07 (leak containment; one replicate invalidated and rerun)

Leak audit of T1-B-1 showed the subject agent escaped its replicate directory
and read eval harness files (`run_replicate.sh`, probe scripts, sibling
replicate listings) because replicate worktrees originally sat directly inside
`_eval/VoicePi/` alongside the harness. Per the protocol, that replicate is
invalid: its transcript was quarantined as `T1-B-1.CONTAMINATED.jsonl` and the
run is being repeated once. Replicate worktrees were moved under
`_eval/VoicePi/reps/` so the harness layout is no longer visible from a naive
parent-directory listing; probe files, transcripts, and this audit tree remain
outside every replicate. Additionally, three replicate worktrees (T1-A-1,
T1-C-1, T2-A-1) whose directories had been wiped by the validator-bug reruns
were restored at their final agent commit SHAs from the object database
(commits existed because both task prompts require committing); their final
transcripts confirm all work was committed. No scoring rules changed.
