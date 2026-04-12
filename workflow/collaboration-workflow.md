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
- Reviews the Worker Agent's plan before implementation.
- Approves, narrows, or blocks scope and subtasks.
- Reviews implementation proof before any commit approval.
- Decides whether a slice is intermediate, commit-ready, deferred, or honest stop.
- Approves the final gate and commit scope.
- Verifies that required documentation was updated and matches the landed behavior.

## Core rule

The Worker Agent must always send a plan to the Master Agent before implementation.
No code changes start until that plan is reviewed and approved.
That plan must include the exact subtasks the Worker Agent will execute if approved.
After the Master Agent approves, the Worker Agent must create those approved subtasks and track them visibly before coding.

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
7. Implement only the approved scope and approved subtasks.
8. Send implementation review to the Master Agent before commit.
   - Implementation review must validate each requirement against the actual diff, not just restate the plan.
   - Implementation review must confirm the docs changed in this slice.
   - Implementation review must report the created subtask IDs and their completion state.
9. Prove the active task is improved (tests pass, build succeeds, behavior verified).
10. Prepare the commit-ready slice.
11. Run the project's regression/verification gate as the final pre-commit step.
12. Commit only after the Master Agent reviews:
    - the active task proof
    - the regression/verification results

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
- No commit without approved implementation review.
- No commit without required documentation updates for the affected owner.
- No commit approval without the applicable verification gate.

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

## Worker Agent reply format

Every Worker Agent reply to the Master Agent must use this compact template:

```text
[ReplyType] PLAN ONLY | IMPLEMENTATION REVIEW | INTERMEDIATE STATUS | COMMIT REQUEST
[Slice] <one semantic boundary>
[DecisionNeeded] <plan approval / review decision / commit approval / none>
[Scope] <exact files in scope>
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
- If a reply relies on a threshold, tolerance, or numeric guard, it must briefly justify why that number is principled and not a magic constant.
- For implementation reviews, validation must check the actual diff and proof, not restate the intended plan.
- `[DirtyTracked]` must list the actual current dirty tracked files before cleanup. If none, say `none`.
- `[Docs]` must name the exact documentation path for the slice when docs are required.

## Honest stop criteria

- "Honest stop" requires concrete proof that the remaining differences are insubstantial or true limits of the approach.
- Metric-only arguments are not enough; the Worker Agent must demonstrate with specific evidence.

## Verification rules

- The project's test suite / regression gate is the final pre-commit gate, not an early exploration step.
- Before any verification run, the active slice must be isolated in the worktree. Unrelated dirty tracked files must be stashed, excluded, or otherwise kept out of the run.
- Do not use verification results as proof before the active task is actually fixed.
- Active task proof is required first, but it is not enough by itself for commit approval.
- Full regression verification is also required.
