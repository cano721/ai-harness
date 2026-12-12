---
description: Start a project-local tag-based release with the graph runner. Use when the source branch (for example develop) is ready to ship as a new version: it fixes the version, cuts the release branch, opens the release pull request, and, as far as the personal delivery level allows, merges it with a merge commit, tags it with notes, and records it; not for feature work, bug fixes, or hotfixes.
argument-hint: "[버전 x.y.z]"
---

# Release

This is a project adapter, not the source of project policy. Read these files in order before releasing:

1. @AGENTS.md
2. @.ai-harness/workflows/release.md
3. @.ai-harness/workflows/release-graph.json
4. The personas and `.ai-harness/docs/` files selected by the workflow

The project workflow and graph are authoritative. The repository facts the runner uses live in `.ai-harness/harness.json` under `release_policy`: `flow` (`tag` or `unknown`), `evidence`, `base` (the released branch, for example `main`), `source` (the branch that is released, for example `develop`), `branch_prefix` (for example `release/v`), `tag_prefix` (for example `v`), `prepare_cmd` (updates the version files and the changelog for the release), `notes_cmd` (prints the release notes), `generate_notes`, `verify_cmd` and `verify_timeout_minutes` (confirms the release is out), `record_cmds` (bookkeeping after the tag, such as milestones), `version_cmd` (prints the current `x.y.z` of the version files), `bump_cmd` (prints `major`, `minor`, or `patch` for the next version), and `checks` and `final_checks` (the commands that must pass on the release branch; `final_checks` are the broad ones, left to the release pull request's remote CI when the repository has CI configuration). Empty extension points are skipped. When `release_policy` is missing or `flow` is not `tag`, the runner refuses to start; run `/ai-harness:harness-init --sync` to detect how the repository releases.

## Graph runner

Start a release with the runner; do not cut the branch, tag, or merge by hand when it is available:

```bash
bash .ai-harness/workflows/workflow-driver.sh start --workflow release --version <x.y.z>
```

`--version` is optional: without it the runner runs `bump_cmd` and applies its `major`, `minor`, or `patch` to the higher of the latest version tag and the current version; when `bump_cmd` is empty or fails, the plan stops and asks for `--version`. `--request` is optional for a release. The runner checks the version itself: `x.y.z`, no tag `<tag_prefix><x.y.z>` on origin yet, above the latest version tag, and above the current version that `version_cmd` prints. Start from a clean work branch or worktree, not from `base` or `source`.

To stop, wait for, resume, or check on a run, follow `.ai-harness/workflows/runner-control.md`; read it before you stop or wait for a run.

Steps, as the graph defines them:

1. **plan** (the runner, no model) — reads the tags on origin, checks out `origin/<source>` in a temporary detached worktree (removed afterwards; your HEAD does not move), runs `version_cmd`, `bump_cmd` when there is no `--version`, and `prepare_cmd` there as a dry run with `HM_RELEASE_VERSION` and `HM_RELEASE_TAG`, and writes the plan: the version and why, the latest tag, the current version, the snapshot commit, the commits since the latest tag, the files the dry run changed, and the `checks` and `final_checks` (`release_policy.checks` and `final_checks` plus any `--check`; `final_checks` are marked `(left to remote CI)` when remote CI is the final gate). An existing tag, a version not above the latest tag or the current version, or a failing command stops the run with the reason. Feedback on the plan reruns the same steps and records the feedback in the plan; to change the version, start again with `--version`. It waits for approval like a brief (`승인` then `resume`, or `approve` in a terminal; `HM_APPROVAL=auto` approves it).
2. **prepare** (the runner) — `git fetch origin <source>`, cut `<branch_prefix><x.y.z>` from `origin/<source>`, run `prepare_cmd` with `HM_RELEASE_VERSION` and `HM_RELEASE_TAG`, commit `chore: release v<x.y.z>`, and run the checks. When the run pushes and the repository has CI configuration (`policy.final_gate` is `remote_ci`, decided at start as for feature runs), only `checks` run here and `final_checks` are left to the remote CI of the release pull request (progress.log, the state `final_gate`, the pull request body, and the done report say `final checks left to remote CI`); otherwise `checks` and `final_checks` both run. A failure goes to a person; a release never repairs code.
3. **publish** (the runner, no model) → **remote_ci** — a normal push of the release branch and a pull request into `base` titled `chore: release v<x.y.z>` (with the milestone `v<x.y.z>` when one is open) whose body carries the plan, the snapshot, and the checks; an open pull request for the branch is reused, and one into another base, or a remote branch of the same name that is not an ancestor, stops at a person. Then the remote CI of the pushed commit; a failure goes to a person without a merge or a tag. A pass records the `base` tip at that moment (`remote_ci.base_head`).
4. **merge** → **post_merge_verify** — only when the personal delivery level (`HM_DELIVERY_LEVEL`, per repository `HM_DELIVERY_LEVEL_REPOS`) is `merge` or `deploy`, and never in an unattended run. The release is merged with a merge commit only (`gh pr merge --merge`), whatever squash setting the host allows; a repository that forbids merge commits stops at a person. Then the CI of the merge commit — unless the merge commit has exactly the two parents the release pull request CI passed on (`remote_ci.base_head`, then `remote_ci.head`), so its tree is the tested merge tree: the runner then records `post_merge.target_ci` as passed (`reported: same_tree`) with the compared SHAs and the tree in progress.log, and does not wait. Different parents, missing records, or a merge commit it cannot fetch mean it waits for the CI on `base` as before and logs why.
5. **release** — `notes_cmd` writes the notes. Empty notes or a failing notes command stop before any tag. GitHub: `gh release create <tag> --target <merge commit> --notes-file <notes> --latest` (`--generate-notes` when `generate_notes` is true); other hosts: an annotated tag with the notes, pushed. An existing tag is never created again.
6. **verify** — level `deploy` only: `verify_cmd` with `HM_RELEASE_VERSION`, `HM_RELEASE_TAG`, `HM_MERGE_COMMIT`, `HM_BASE_BRANCH`. A failure is checked again on `resume` until `verify_timeout_minutes` (default 60), then goes to a person.
7. **record** — each `record_cmds` entry in order with the same variables; a failure stops the rest and goes to a person.
8. **sync** — whether `source` can fast-forward to `base`. The runner never pushes `source` or `base` and never opens a pull request into `source`: when it can, it leaves the command (`git switch <source> && git merge --ff-only origin/<base> && git push origin <source>`) in the report for a person; when `source` moved after the snapshot, it leaves a pull request from `base` into `source` merged with a merge commit (GitHub: `gh pr create --base <source> --head <base> …` then `gh pr merge <PR> --merge`, never squash) and the plain git alternative (`git switch <source> && git merge --no-ff origin/<base> && git push origin <source>`).

The release ships the snapshot that prepare cut (`source_commit`). When `source` moves during the run, the runner does not catch up and does not run the checks again: before publish and before the merge it counts the commits that reached `source` after the snapshot, records them in `release.source_drift`, and the pull request body, the done report, and `status` state the snapshot commit and how many commits go to the next release. The main to develop merge commit then carries the released changelog fragment deletions back to `source`, so the next release does not ship them again.

Delivery level `pr` (or no level) stops after remote CI and leaves the remaining manual steps in the report: `gh pr merge <PR> --merge`, then the tag and notes. `status` shows the stage, what was published, and why the run stopped. The runner picks the node runtime from `--runtime`, then `HM_RUNTIME_REPOS` (matching repository), then `HM_RUNTIME` in `~/.ai-harness/config`, then the calling CLI and integrations; pass `--runtime` only when the user asks for a specific CLI.

## Without the runner

Follow `release-graph.json` in this conversation with the same rules: approval before any branch, commit, or push; a merge commit only; no tag without notes; ship the snapshot cut by prepare without catching up when `source` moves; no force push and no direct push to `base` or `source`.

## Request

$ARGUMENTS
