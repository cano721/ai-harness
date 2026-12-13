---
description: Start a project-local change review workflow. Use for a PR, local diff, completed feature, bug fix, migration, or release candidate; not for exploratory code reading without a change to assess.
argument-hint: "<PR 번호, 브랜치, 또는 diff>"
---

# Review Change

This is a project adapter, not the source of project policy. Read these files in order before reviewing:

1. @AGENTS.md
2. @.ai-harness/workflows/review.md
3. @.ai-harness/workflows/review-graph.json
4. The reviewer persona and `.ai-harness/docs/` files selected by the workflow

The project workflow and graph are authoritative. They define review scope, risk checks, finding severity, repair ownership, required verification, re-review, and escalation conditions.

When the change alters what users see or operate and the graph has a `ui_review` node, list the affected screens as UI scenarios (with the mockup source — file, frame, or node — when a mockup exists) and, after the code review has no blocking findings, verify them with the project `ui-review` skill (`.agents/skills/ui-review/SKILL.md` or `.claude/skills/ui-review/SKILL.md`) and `.ai-harness/docs/ui.md`: render and operate each scenario in the render target `ui.md` declares for that screen (chromium when none; never another engine in its place unless the manifest ui_review.accept_substitute opts in and a substitute render of an accepted kind shows zero difference, which the pull request then lists as not verified in the real app) without changing the working tree. A blocking UI issue is a blocking finding. If the screens could not be rendered or operated, report the UI as unverified, not the change as done. The runner then stops at `user_decision` (ui_unverified) and says why a person decides: approval auto stands in for the brief approval only. A person who accepts the evidence as it is continues the run with `resume --run <id> --accept-ui [--reason "<reason>"]` (a terminal answer, or "승인" typed in the conversation after the stop when no pre-approval Bash node ran); the runner records the acceptance and continues through the graph (publish when the review delivers, otherwise done). A run stopped by a blocking UI finding is not accepted this way.

Perform the initial review read-only. Report the workflow-required findings with evidence; do not report completion while a blocking finding remains. Modify files only in an authorized repair the graph routes to.

Repair approval follows `HM_APPROVAL_REPOS` > `HM_APPROVAL` > default `human` in `~/.ai-harness/config`; ignore legacy manifest `approval` and tell the user once to move it to personal settings. The runner records the resolved mode and source in run state. Committing and pushing a repair follows `git_policy` in `.ai-harness/harness.json`: `pr-only` (the older value `merge` reads the same) — commit and push the reviewed change's work branch with a normal push; `direct` — commit and push the current branch with a normal push; missing or any other value — do not commit or push unless separately authorized. Outside the delivery below, do not open a new PR from a review, and never merge, force-push, or change project policy without separate authorization. The repair limit is `limits.max_repair_attempts` in the graph. The runner picks the node runtime from `--runtime`, then `HM_RUNTIME_REPOS` (matching repository), then `HM_RUNTIME` in `~/.ai-harness/config`, then the calling CLI and integrations; pass `--runtime` only when the user asks for a specific CLI.

Delivery: when the personal delivery level (`HM_DELIVERY_LEVEL_REPOS` for this repository, then `HM_DELIVERY_LEVEL`) is `merge` or `deploy`, `git_policy` is `pr-only`, and the change under review is the work branch checked out in this repository (HEAD is a branch other than the base, the request names no pull request), a passing review continues like a feature run: the runner's publish commits exactly the reviewed tree (repairs and reviewed uncommitted changes included), pushes, and opens the pull request, then remote CI, the runner's merge, and the post-merge checks follow. The delivery level is the standing consent for that; repair consent still follows the approval mode above, also for a remote CI failure. A review of another pull request, a review on the base branch, level `pr` or unset, or a graph without the delivery nodes ends at done as before. In such a repository commit the change and run this review instead of opening a pull request with `gh pr create` — the PR delivery guard blocks that for Claude Code.

## Graph runner

When `.ai-harness/workflows/workflow-driver.sh` exists, run the review through it instead of following the graph yourself. The runner executes `review-graph.json` outside the model: scope and inspect run without changing the working tree (ui_review runs the app before any agreement, so run untrusted branches in an isolated environment), classify routes the findings, a repair starts only after the person agrees to it (or by policy under `HM_APPROVAL=auto`), verify is the checks the runner executes itself, and re_review and ui_review follow.

To stop, wait for, resume, or check on a run, follow `.ai-harness/workflows/runner-control.md`; read it before you stop or wait for a run.

1. `bash .ai-harness/workflows/workflow-driver.sh start --workflow review --request "<the PR, branch, or diff to review>"` runs scope, inspect, and classify. Exit 0 means no blocking findings remain; report the review (for a delivered review, also the pull request, remote CI, merge, and post-merge checks the runner printed). Exit 10 means blocking findings could be repaired: show the findings and the checks as printed and ask whether to repair them. Exit 20 means a finding needs a product or scope decision; show it.
2. When the user types `승인` or `approve` to the repair, run `resume --workflow review`. The runner accepts only a message the user typed after the findings were shown, read from the session transcript. Never write, quote, or simulate an approval yourself. If the runner prints that the run can be approved only with approve in a terminal (`터미널에서 approve로만`), a node that could run Bash ran before the approval, so a typed `승인` is ignored: tell the user to run `bash .ai-harness/workflows/workflow-driver.sh approve` in their own terminal (it continues the run there) instead of running resume again. If the user does not want a repair, run `bash .ai-harness/workflows/workflow-driver.sh decline --workflow review [--reason "<why>"]`: it needs no terminal, repairs nothing, keeps the findings as the review result, and ends the run for a person (exit 20). When checks fail after a repair, the next repair fixes only the agreed findings and the check failures they caused; failures outside that scope are reported, not fixed. On an old review graph without a `ui_review` node, a run that changed screen files ends for a person saying the screens were not reviewed. The agreement covers the findings shown; when a re-review or the UI check finds one outside them, the runner stops again with exit 10 and shows it, and the same rule applies.
3. Report the outcome by exit code as above; 30 incomplete (show the cause, then `resume` after it is fixed); 40 invariant violation (stop and show it). `status --workflow review` shows the current node and history.

Without delivery the runner leaves repairs uncommitted; after it reports done, commit and push them as `git_policy` says above. A delivered review commits through publish, and done reports why a review was not delivered when the level is `merge` or `deploy`. If the runner is missing, follow the graph in this conversation as described above.

## Request

$ARGUMENTS
