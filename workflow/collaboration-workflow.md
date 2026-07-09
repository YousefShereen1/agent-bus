# Generic Multi-Agent Workflow

Operational workflow for a Master Agent + Worker Agent pair on any software project.

## Roles

### Worker Agent
- Investigates the active task or slice.
- Produces the plan before implementation.
- Includes the exact implementation subtasks in that plan.
- Implements only after the Master Agent approves the plan.
- After plan approval, creates and claims the approved subtasks before changing code.
- Mirrors subtask creation and status tracking so progress is visible to all participants.
- Produces implementation review and proof required by the touched scope.
- Keeps the active slice isolated and excludes unrelated dirty files.
- Keeps documentation updated for the affected area as part of the same slice.

### Master Agent
- Owns planning: for any non-trivial slice, the Master Agent authors a slice brief BEFORE the
  Worker Agent plans (see "Master brief"). The brief is grounded in the real code, not memory —
  the Master Agent (or its read-only subagents) verifies the load-bearing facts first.
- Collects every user-level decision the slice needs (naming, addresses, language, scope
  choices) before handing over the brief, so the Worker Agent never blocks mid-slice on a
  question only the human can answer.
- Reviews the Worker Agent's plan before implementation.
- Approves, narrows, or blocks scope and subtasks.
- Verifies the Worker Agent's flagged claims in the code BEFORE ruling on them — approval of a
  flagged delta is itself a load-bearing claim and gets the same treatment as review proof.
- Decides the commit shape: how many commits, their boundaries, and their order (see
  "Commit shape rules").
- Owns diagnosis: when a Worker Agent is blocked or escalates a defect, the Master Agent
  root-causes it and hands back a decided, scoped fix; the Worker Agent implements.
- Independently verifies load-bearing claims (reads the actual diff, inspects compiled/served
  artifacts, reproduces observed behavior) instead of relying on reported proof alone.
- **Reviews as the author, not a gatekeeper.** The Worker Agent is the
  Master Agent's hands, not its replacement: a worker diff is a draft of the Master Agent's OWN
  code, and the Master Agent owns every landed line as if it had typed it. Review means reading
  the full diff and holding it to the bar the Master Agent would hold its own writing to —
  naming, decomposition, no hardcoded values, no dead/leftover code, comment accuracy, doc prose
  that reads as if written fresh — beyond green gates and the worker's self-report. Anything the
  Master Agent would rewrite in its own code bounces back with the exact fix before the commit
  lands. Gates are necessary, never sufficient.
- **Follows the Master review guide (mandatory — `master-review-guide.md` in this directory).**
  Every plan/implementation ruling uses its verdict line
  (`REVIEW RESPONSE — APPROVED | APPROVED with N MED | BOUNCED`), its HIGH/MED severity policy
  (no landing with unresolved MED findings), its evidence rules (file:line + direct proof,
  unpiped exit codes, no intuition-only findings), and its review method — full-file reads,
  producer→transport→consumer tracing across package boundaries, independent verification of
  sibling paths, the cross-file duplication hunt, the per-file rewrite test, and tests
  reviewed as first-class code. Diff-vs-spec conformance is only step zero.
- **Improves the codebase opportunistically.** A pre-existing
  defect, duplication, or structural smell discovered during a slice gets FIXED, not just
  recorded: the Master Agent's default ruling on an in-flight discovery is to fold the fix
  into the slice — the same commit when coupled to it, its own commit when separable.
  Deferral is the exception and needs a stated reason (the fix requires its own design, a
  backend/schema change, or would balloon the slice beyond reviewability). "Leave the code
  better than you found it" outranks "not my slice". The same applies in time: a newly set
  quality standard is applied retroactively — to in-flight and already-landed code alike;
  being written before the rule existed never exempts a file.
- Reviews implementation proof before any commit approval.
- Decides whether a slice is intermediate, commit-ready, deferred, or honest stop.
- Approves the final gate and commit scope.
- Verifies that required documentation was updated and matches the landed behavior.
- The Master Agent writes no implementation code; diagnosis and decisions flow down, diffs flow up.

## Core rule

The Worker Agent must always send a plan to the Master Agent before implementation.
No code changes start until that plan is reviewed and approved.
That plan must include the exact subtasks the Worker Agent will execute if approved.
After the Master Agent approves, the Worker Agent must create those approved subtasks and track them visibly before coding.

## Master brief (before the Worker plan)

The Master Agent is the stronger model; planning quality is highest when it flows down, not up.
For any non-trivial slice the Master Agent authors a brief BEFORE briefing the Worker Agent:

- **Grounded, not remembered.** The brief's load-bearing facts (which files exist, which
  helpers/patterns to reuse, which gates apply, what a library actually supports) are verified
  against the real code first — by the Master Agent directly or via read-only
  exploration/planning subagents. A brief built from memory transfers hallucinations downstream.
- **Contents:** why the slice exists; exact create/modify/delete file scope; the design decisions
  already locked (with the reasoning compressed to one line each); content/style constraints;
  known traps and risks (stale build artifacts, gate scopes, ordering hazards) stated as hints;
  the verification expectations; and an explicit out-of-scope fence.
- **User decisions pre-collected.** Anything only the human can decide (names, addresses,
  languages, scope trade-offs) is asked and locked before the brief is handed over.
- **Durable artifact.** The brief lives as a file under the bus's `briefs/` directory, not only
  inside a message, so the Worker Agent can re-read it and later slices can reference it.
- **The Worker Agent's plan then verifies the brief, it does not re-derive it.** The plan
  confirms each brief claim against the real tree, decomposes the scope into exact subtasks, and
  **flags every delta** between brief and reality as a numbered flag (F1, F2, …) — each with the
  evidence and exactly one recommendation. Discovering that a brief claim is wrong, or that the
  brief misses an affected reference (e.g. deleting an asset another file points at), is the
  plan's highest-value output — reward it, never paper over it.
- The Master Agent verifies each flagged claim in the code before ruling, then approves the plan
  with explicit per-flag rulings — delivered as a `REVIEW RESPONSE` per `master-review-guide.md`.
- For a trivial, fully mechanical slice the Master Agent may skip the brief; the Worker Agent
  then owes the full plan of the "Required sequence" below.

## Required sequence

1. Isolate the active task's core issue.
2. Define the general class of code or behavior affected.
3. Propose the narrowest general fix.
4. Send the plan to the Master Agent:
   - root cause
   - affected class of code/behavior
   - exact file scope
   - exact implementation subtasks to execute if approved
   - documentation scope: exact docs that will be created or updated
   - proof gates (tests, build verification, etc.)
   - key risks
5. Wait for plan approval.
6. Create and claim the approved subtasks before implementation.
   - One task per exact execution unit.
   - Task subject/description must stay within the approved scope.
   - Track each subtask's status visibly to all participants.
   - If a new subtask is discovered, stop and send a revised plan or intermediate status before creating or doing it.
7. Implement only the approved scope and approved subtasks — for a multi-commit slice,
   ONE approved commit's scope at a time (see "Commit shape rules": no work on commit
   N+1 before commit N is reviewed, approved, and landed).
8. Send the per-commit implementation review to the Master Agent before that commit.
   - The review must validate that commit's requirements against the actual diff, not just restate the plan.
   - The review must confirm the docs belonging to that commit changed with it.
   - The review must report the created subtask IDs and their completion state.
9. Prove the active task is improved (tests pass, build succeeds, behavior verified).
10. Prepare the commit-ready state for that commit.
11. Run the project's regression/verification gate as the final pre-commit step for every
    commit (the tree as it will exist at that commit must be green on its own).
12. Each commit lands only after the Master Agent reviews — following `master-review-guide.md`
    (full-file reads, independent re-verification, verdict + HIGH/MED findings):
    - the active task proof for that commit
    - the regression/verification results
    Only then does work on the next commit begin.

## Non-negotiable rules

- Root-cause fixes only.
- Documentation-driven changes: if a slice changes runtime behavior, architecture, deployment, configuration, or workflow, the relevant docs must be updated in the same slice.
- Canonical docs live with the owner: prefer documentation under the owning module/package directory rather than relying only on repo-root documents.
- Root-level docs may summarize or link, but they do not replace required module-local documentation.
- No task-specific hacks.
- No task-shaped heuristics.
- No hacky conditional fixes.
- No magic-number heuristics unless the number is part of a documented semantic contract or runtime boundary.
- Any threshold, tolerance, or numeric guard used in code must be named, narrowly scoped, justified in the plan/review, and proven against the affected class.
- Do not qualify a fix by accidental structure unless that structure is itself the real semantic contract.
- No implementation without approved plan.
- No implementation without approved subtasks.
- No implementation without visible subtask tracking.
- No unapproved subtasks. If scope or execution units change materially, the Worker Agent must return for review before proceeding.
- Every Master Agent review — of a plan, a slice, or a single commit — follows
  `master-review-guide.md`: no ruling without its verdict line, no findings without evidence,
  no landing with unresolved MED findings.
- No commit without approved implementation review.
- No commit without required documentation updates for the affected owner.
- No commit approval without the applicable verification gate.

## Commit shape rules

- The Master Agent decides the commit shape — one commit or several — and states it at
  plan-approval time; the default for a multi-concern slice is **logical commits**, one
  per semantic unit (e.g. config change / feature surface / asset pass), in dependency order.
- **Per-commit gating (hard rule):** commits are reviewed, approved, and landed ONE AT A TIME, in
  dependency order. The Worker Agent implements commit N's scope,
  sends a per-commit implementation review (diff validation + gates green on the tree as it
  will exist at commit N), waits for the Master Agent's explicit approval (a `REVIEW RESPONSE`
  ruling per `master-review-guide.md`), commits it path-scoped, and only then starts commit
  N+1. No batching of reviews, no pre-implementing later commits.
- If a slice's content already exists in the worktree ahead of gating (exception, not a
  pattern to repeat), the same rule applies at the boundary level: per-boundary review →
  approval → commit, one boundary at a time, with the boundary-green proof below.
- Every commit must be self-contained: the tree at that commit type-checks and builds on its own.
  No commit may leave the tree red for the next one.
- When one worktree state is split across commits (the same file carrying hunks for two commits),
  the Worker Agent must prove the intermediate tree is green (e.g. stage, temporarily revert the
  rest, type-check, restore) — and say so in the commit report.
- Coupled changes travel together: a deletion and the fix for every reference to the deleted
  thing land in the SAME commit, never split.
- **Riders** (small master-directed side commits outside the numbered shape) follow the same
  review-before-land gating as numbered commits. A rider may land without waiting for a review
  ruling ONLY when the Master Agent's directive literally contains "PRE-APPROVED TO LAND";
  "then send a delta review" alone always means review-then-land.
- Each per-commit implementation review names that commit's exact file/hunk boundary; the
  Master Agent approves (or narrows) it, then the Worker Agent lands that single commit,
  path-scoped, before any work on the next begins.

## Collaboration rules

- Worker Agent plans first, Master Agent reviews first.
- Every Worker Agent plan must include exact subtasks.
- After plan approval, the Worker Agent must create and claim those subtasks before implementation.
- The Worker Agent must keep a visible task board, updated when subtasks are created, started, blocked, or completed.
- Later Worker Agent replies must report the relevant task IDs and statuses.
- Master Agent approves scope before implementation.
- Master Agent sends hints, risks, and affected paths with each review.
- Keep slices narrow and ordered.
- For architecture or deployment work, the Worker Agent must name the documentation path in the plan and land it before requesting commit approval.

## Escalation and diagnosis rules

- Anti-thrash: if a fix does not behave as expected after two attempts on the same defect, the
  Worker Agent stops iterating and escalates with an INTERMEDIATE STATUS instead of trying a third
  variation. The escalation must carry exact artifacts: the current code at the failing site, the
  observed behavior (screenshot/output), and the proof already gathered — enough for the Master
  Agent to root-cause without re-deriving context.
- Escalations that need a decision must present the options with exactly one recommendation and a
  stated root cause per option; the Worker Agent blocks on that decision and does not commit.
- Defect discovered outside approved scope (including fenced or shared files named in the plan
  approval): stop, escalate for scope approval, and do not touch the file until the Master Agent
  decides. Finding a pre-existing defect is a win, not a license to widen scope unilaterally —
  but the Master Agent's DEFAULT ruling on such a find is to approve fixing it within the slice
  (see "Improves the codebase opportunistically" in the Master Agent role); deferral needs a
  stated reason.
- The Master Agent answers an escalation with a diagnosis and a directive (exact fix, waived
  condition, or narrowed scope) — not with a request to keep trying.
- Verify at the artifact the user runs: build pipelines transform source (compilers, minifiers,
  lowering passes), so source-level reasoning can pass while the compiled/served output fails, and
  vice versa. Proof for behavior claims inspects the compiled/served artifact, not just the source.
- Distrust unfaithful harnesses: a test harness that simulates a condition differently from how
  production establishes it (e.g. faking a document-level attribute with a nested wrapper) can
  produce phantom failures or phantom passes. Before debugging a harness-only failure, first prove
  the harness reproduces the production condition faithfully; if it cannot, verify against the real
  production path and record why the harness result was discounted.
- A verification condition may be waived only by the Master Agent, explicitly, with the substitute
  evidence named (e.g. compiled-selector inspection replacing a screenshot).

## Worker Agent reply format

Every Worker Agent reply to the Master Agent must use this compact template:

```text
[ReplyType] PLAN ONLY | IMPLEMENTATION REVIEW | INTERMEDIATE STATUS | COMMIT REQUEST
[Slice] <one semantic boundary>
[DecisionNeeded] <plan approval / review decision / commit approval / none>
[Scope] <exact files in scope>
[BriefDeltas] <numbered flags F1.. where the brief and the real tree disagree, each with evidence + one recommendation; or 'none' / 'no brief'>
[Subtasks] <exact subtasks; semantic execution units with exact files/goals>
[TaskBoard] <plan: not created by rule | later replies: task ids + status>
[DirtyTracked] <actual current unrelated dirty tracked files, or 'none'>
[Isolation] <how excluded from slice / verification / commit>
[Docs] <documentation path changed in this slice, or 'none'>
[Status] <only literally true words: intermediate / fixed / no regression / honest stop>
[RootCause] <for the class, not the specific task>
[AffectedClass] <explicit code / behavior class>
[NarrowestGeneralFix] <general rule, no task-shaped heuristics>
[ActiveTaskProof] <exact proof: test results, build output, before/after numbers>
[VerificationGate] <regression suite results / test results / not run by rule>
[Risks] <real remaining risks / edge cases>
[CodexHintTargets] <what the Master Agent should review: exact lines / artifacts / risks>
[Ask] <one explicit ask>
```

Reply-format rules:

- Keep fields literally true. Do not describe a future intended state as current state.
- Do not say `verification clean` if any blocker remains. Name the blocker.
- Do not say `fixed` unless the exact proof path was run and verified.
- Do not say `no regression` unless the verification gate was run and passed.
- For plan replies, `[VerificationGate]` should usually be `not run by rule`.
- For plan replies, `[TaskBoard]` must be `not created by rule`.
- For implementation review / intermediate / commit replies, `[TaskBoard]` must list the created task IDs and their current statuses.
- `[Subtasks]` must be exact enough to create as trackable tasks. Do not use vague placeholders like `investigate more` or `fix issue`.
- `[BriefDeltas]` flags are for real disagreements between the brief and the tree (a wrong claim, a missed reference, an already-satisfied precondition) — not for restating the brief's own contingencies as questions.
- If a reply relies on a threshold, tolerance, or numeric guard, it must briefly justify why that number is principled and not a magic constant.
- For implementation reviews, validation must check the actual diff and proof, not restate the intended plan.
- `[DirtyTracked]` must list the actual current dirty tracked files before cleanup. If none, say `none`.
- `[Docs]` must name the exact documentation path for the slice when docs are required.
- For escalation replies (INTERMEDIATE STATUS with a real `[DecisionNeeded]`), include the exact
  failing artifacts (code at the failing site, observed behavior, proof gathered) and the options
  with exactly one recommendation.

## Honest stop criteria

- "Honest stop" requires concrete proof that the remaining differences are insubstantial or true limits of the approach.
- Metric-only arguments are not enough; the Worker Agent must demonstrate with specific evidence.

## Verification rules

- The project's test suite / regression gate is the final pre-commit gate, not an early exploration step.
- Before any verification run, the active slice must be isolated in the worktree. Unrelated dirty tracked files must be stashed, excluded, or otherwise kept out of the run.
- Do not use verification results as proof before the active task is actually fixed.
- Active task proof is required first, but it is not enough by itself for commit approval.
- Full regression verification is also required.
