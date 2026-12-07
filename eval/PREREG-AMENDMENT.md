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
