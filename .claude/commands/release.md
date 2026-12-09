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

The project workflow and graph are authoritative. The repository facts the runner uses live in `.ai-harness/harness.json` under `release_policy`: `flow` (`tag` or `unknown`), `evidence`, `base` (the released branch, for example `main`), `source` (the branch that is released, for example `develop`), `branch_prefix` (for example `release/v`), `tag_prefix` (for example `v`), `prepare_cmd` (updates the version files and the changelog for the release), `notes_cmd` (prints the release notes), `generate_notes`, `verify_cmd` and `verify_timeout_minutes` (confirms the release is out), and `record_cmds` (bookkeeping after the tag, such as milestones). Empty extension points are skipped. When `release_policy` is missing or `flow` is not `tag`, the runner refuses to start; run `/ai-harness:harness-init --sync` to detect how the repository releases.

## Graph runner

Start a release with the runner; do not cut the branch, tag, or merge by hand when it is available:

```bash
bash .ai-harness/workflows/workflow-driver.sh start --workflow release --version <x.y.z>
```

`--version` is optional: without it the plan node proposes the next version from the project's versioning rule (or MINOR when the Unreleased changes include a new feature or a behavior change, otherwise PATCH). `--request` is optional for a release. The runner checks the version itself: `x.y.z`, no tag `<tag_prefix><x.y.z>` on origin yet, and above the latest version tag. Start from a clean work branch or worktree, not from `base` or `source`.

To stop a running release run, use only `bash .ai-harness/workflows/workflow-driver.sh stop [--run <id>] [--reason "<why>"]`: it ends just the processes that run recorded. Never kill the runner or agent sessions by pattern (`pkill`, `killall`, `pgrep -f`); the same pattern matches other runs and sessions on the machine. When you start the runner detached from the session (nohup and the like), wait for its end with `bash .ai-harness/workflows/workflow-driver.sh wait [--run <id>]` (run it with the tool's background run to get the completion notice): it prints one line `run <id> · <status> · <message>` and exits with the run's code (124 when `--timeout <seconds>` passes first). Do not wait with `pgrep -f` or a command-line pattern — the watching command itself and other runs match the same pattern. `status` shows a stopped run and a run cut off outside the runner (`stale`); continue either with `resume`. To check progress from another worktree or session, `bash .ai-harness/workflows/workflow-driver.sh ps` lists the runs of every repository on this machine (add `--all` for finished ones) with node, elapsed time, last progress line, and whether the runner is alive. For a progress check that ends, use `watch --once [--lines N]` (the last N progress lines, 50 by default) instead of `watch`, which follows until Ctrl+C. To judge whether a running run is stuck, read `status`: it shows how long the node and the last progress line are, and a `quiet:` line when a live runner wrote no progress line for `HM_RUN_QUIET_MINUTES` (10 by default).

Steps, as the graph defines them:

1. **plan** (read-only) — the version and why, what ships, and the `checks` and `final_checks` to run on the release branch. It waits for approval like a brief (`승인` then `resume`, or `approve` in a terminal; `HM_APPROVAL=auto` approves a plan that records its choices as decisions).
2. **prepare** (the runner) — `git fetch origin <source>`, cut `<branch_prefix><x.y.z>` from `origin/<source>`, run `prepare_cmd` with `HM_RELEASE_VERSION` and `HM_RELEASE_TAG`, commit `chore: release v<x.y.z>`, and run the checks. A failure goes to a person; a release never repairs code.
3. **publish** → **remote_ci** — a normal push and a pull request into `base` titled `chore: release v<x.y.z>` (with the milestone `v<x.y.z>` when one is open, and the plan's `결정 사항`), then the remote CI of the pushed commit.
4. **merge** → **post_merge_verify** — only when the personal delivery level (`HM_DELIVERY_LEVEL`, per repository `HM_DELIVERY_LEVEL_REPOS`) is `merge` or `deploy`, and never in an unattended run. The release is merged with a merge commit only (`gh pr merge --merge`), whatever squash setting the host allows; a repository that forbids merge commits stops at a person. Then the CI of the merge commit.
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
