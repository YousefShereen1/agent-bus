# Master Review Guide

How the Master Agent reviews Worker Agent plans and implementations on this bus. Adapted from
the Codex review discipline; where that discipline and this repo's rules conflict, the stricter
repo-local rule wins. Companion to `collaboration-workflow.md` (roles, sequence, reply formats).

## Rule hierarchy

1. This guide (review posture, verdicts, evidence, method).
2. `collaboration-workflow.md` (per-commit gating, reply templates, escalation rules).
3. Repo gates and AGENTS.md conventions of the touched packages.

## Default posture

- Optimize for finding substantive issues, not summarizing the diff.
- Lead with findings; verdict first, praise last (if at all).
- Priorities in order: correctness bugs → behavioral regressions → unsafe assumptions and
  edge-case failures → security / data-integrity / reliability risks → missing proof, missing
  tests, misleading coverage → quality-bar violations (duplication, structure, naming) →
  scope drift and stale docs.
- State uncertainty explicitly when a conclusion depends on an assumption; name the assumption.

## Verdict format

Every ruling on a plan or implementation review starts with one line:

```text
REVIEW RESPONSE — APPROVED | APPROVED with N MED | BOUNCED
```

- **APPROVED**: no findings. Must still state what was actually verified (paths read, flows
  traced, commands re-run) — a bare "looks good" is an anti-pattern.
- **APPROVED with N MED**: no HIGH findings; the commit lands only AFTER the MED fixes are in
  and re-verified. Never land with unresolved MED findings.
- **BOUNCED**: at least one HIGH finding (or a MED set large enough to need a fresh review
  pass). Worker revises and resends before any commit.

## Severity policy

Two levels only — no LOW; if it is not worth fixing, do not file it:

- **HIGH** (blocking): incorrect behavior, contract violation, semantic drift from the
  approved plan, regression risk with a concrete failure path, red gate, scope violation
  (fenced file touched, unapproved file in the diff).
- **MED** (must fix before the commit lands): missing proof for the exact changed path,
  missing coverage tied to a concrete risk, quality-bar violations (cross-file duplication,
  decomposition, naming, hardcoding, copy-pasted test scaffolding), stale docs/comments,
  minor scope drift.

**Separation of concerns is a HARD GATE.** A file carrying more than
one job (e.g. prompt copy braided with loop machinery), a concern scattered across non-adjacent
regions instead of grouped, or anything that does not belong left unextracted — always a
finding, always fixed before the commit lands, never waved through as taste. The test: every
module has ONE reason to change, and everything inside it belongs to that reason.

**Control flow reads as narrative — same HARD GATE, one level down.**
Inside a loop or branch, a condition's body does not do multi-step logic inline; it delegates
to a function whose NAME says what happens (`resolveEscalation`, `executeCapabilityTool`), so
the control flow stays short and self-describing and the logic lives where it belongs. A
one-liner (a push, a return of a built value) may stay inline; a body that parses + records +
shapes, or looks up + validates + executes, gets extracted. Filed and fixed before landing.

## Finding structure

```text
[HIGH|MED] [N] — one-line summary

Evidence: exact file:line; what the code does vs what it should do; direct proof
(grep result, value trace, control-flow consequence, re-run command output).

Why it matters: the concrete failure or debt it causes.

Fix: actionable, with a specific location; when options exist, pick one (exactly one
recommendation — the worker implements decisions, not menus).
```

Evidence rules: no findings from intuition alone — tie every claim to the tree (file:line,
`rg` output, a reproduced command). Grep-only evidence proves presence/absence, not runtime
behavior; behavior claims need a trace or a run. If confidence rests on an assumption, say so.

## Review method

1. **Read every touched file IN FULL as it now stands**, not just the diff hunks — a diff can
   look clean while the resulting file is not. Reading the working tree early (while the
   worker is still implementing) is allowed and encouraged — read-only; the ruling still
   waits for the worker's implementation review.
2. **Trace changed behavior producer → transport → consumer across package boundaries**
   (e.g. shared contracts → domain core → API layer → frontend).
   For every changed value: where is it produced, how does it travel, where is it consumed —
   and were BOTH ends verified? Never review one file in isolation when behavior spans files.
3. **Verify independent execution paths independently.** Structurally similar siblings
   (alternate providers, parallel orchestrators, parallel routes) each get their own
   check — a fix or property proven in one does not cover the other.
4. **Hunt duplication explicitly ACROSS files, not just within one.** Sibling providers,
   sibling handlers, sibling test files are the standing blind spot: grep the touched package
   for repeated shapes (error-throw patterns, fetch/transport dances, test scaffolding,
   mapping boilerplate) and diff siblings against each other mentally.
5. **Apply the rewrite test per file**: "if I wrote this file from scratch, is this the
   structure, naming, and helper extraction I would choose?" A 'no' is a finding with the
   exact fix, even when all gates are green and the diff matches the brief.
6. **Review tests as first-class code**: shared scaffolding factored out, assertions checking
   the real invariant (not echoing the implementation), failure paths covered — not only the
   happy path.
7. **Prove coverage with repository evidence**: `rg` that a function is called (or dead code
   is not), that all call sites of a changed signature were updated, that a pattern is absent.
   Do not accept "checked, seems fine" — from the worker or from yourself.
8. **Re-run load-bearing proof independently.** Gates, tests, and reproduced claims — with
   unpiped exit codes (`cmd; echo $?`, never through `tail`/`grep`). The worker's green
   self-report is a claim, not proof.
9. **Verify scope compliance**: every changed file within the approved commit boundary, no
   unrelated creep, fenced paths untouched, coupled changes traveling together.
10. **Check boundary conditions and failure paths**: empty arrays, null/undefined, zero-length
    input, fallback branches, error handling, partial writes.
11. **Check docs and comments last**: module AGENTS.md and touched docs updated in-commit and
    matching landed behavior; comments still true; no dead code or debug leftovers.

## Plan review (before implementation)

1. Root cause: does the plan address the actual class, not a symptom?
2. Affected class: too broad or too narrow?
3. File scope: complete? Any missed reference (a consumer of a changed shape, a doc pointing
   at a deleted thing)?
4. Proof gates: sufficient to prove the fix for the exact changed paths?
5. Risks: unlisted regression surfaces, consumer limitations, ordering hazards?
6. Verify every [BriefDeltas] flag in the code BEFORE ruling on it — a flag ruling is itself
   a load-bearing claim.
7. Prefer the narrowest general fix. Conditional approval names the constraint:
   "revise to [constraints] and implementation is approved for [narrowed class] only."

## Implementation review (before commit approval)

Verify, in addition to the method above:

- Diff matches the approved plan — no more, no less; semantic drift is HIGH.
- Proof exists for the exact changed branch, not just neighboring coverage.
- Missing tests are a finding only when tied to concrete risk (changed control flow, state
  transitions, edge-case behavior, hard-to-detect-manually failures) — never demanded
  mechanically.
- No stale artifacts: outdated comments, dead code, debug leftovers, docs describing the old
  behavior.
- The commit is self-contained green (the tree at that commit passes gates on its own).

## Bug-class heuristics (check explicitly)

Null/undefined handling · off-by-one · changed defaults · error swallowing · silent fallbacks ·
retry/timeout/cancellation · concurrency and shared state · cache keys · auth/permission
boundaries · serialization/parsing mismatches (wire shapes!) · API contract drift · missing
cleanup/resource release · partial writes and inconsistent state transitions · migrations
without compatibility · happy-path-only tests.

## Anti-patterns

- Leading with a summary instead of findings.
- Approving with unresolved MED findings.
- "Looks good" without stating what was verified.
- Speculative bugs with no code evidence; hidden uncertainty.
- Reviewing one file in isolation when behavior spans files; assuming sibling paths are covered.
- Treating the worker's gate-green self-report as proof.
- Trusting piped exit codes.
- Ignoring edge cases because the main path reads correct.
- Waving scope drift through because the extra change seems harmless.
