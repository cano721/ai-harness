---
name: feature-runner-model
description: "Dev-only check for this repository: TLA+ model of the feature graph runner (workflow-driver.sh + feature-delivery-graph.json) — approval before any write node, auto-policy approval conditions, revise during deliver, and the repair / brief-rewrite / base-sync limits. Use when a change touches the approval, brief, deliver, review, repair, publish, remote_ci, merge or sync_base code of templates/workflow-driver/workflow-driver.sh, the revise/approve commands, or the transitions or limits of templates/implement-feature/references/feature-delivery-graph.json."
---

# feature-runner-model

The model is `tla/FeatureRunner.tla`. It checks every order of runner steps, agent outputs and people's commands (approve, revise) within small bounds. It is a development aid for this repository only: it is not shipped with the plugin and not run by CI.

## Promises checked

| Property | Plain sentence | Harm if broken |
|---|---|---|
| `WriteOnlyAfterApproval` | deliver, repair, publish and sync_base are reached only for a brief version that a person approved or the auto-policy approved. | Code is changed, pushed or merged for a brief nobody accepted. |
| `AutoApprovalSound` | Auto-policy approves only a brief with empty needs_human, no open_questions, and every completion condition mapped. | An unattended run ships a choice only a person may make. |
| `ReviseOnlyAtRepairStop` (#1301) | revise reopens `user_decision` only when repair handed the run over. | A run stopped by an unverified UI, a failed publish or a blocked merge restarts from the brief. |
| `WithinLimits` | attempts since the last revise at a repair stop ≤ limits.max_repair_attempts, brief_rewrites ≤ max_brief_rewrites, base_syncs ≤ max_base_syncs. | A limit is exceeded silently. |
| `RunnerStops` (liveness) | Every stretch in which the runner process runs ends: in a terminal node or by exiting to wait for a person. | The runner loops forever, burning model calls. |
| `AcceptedReviseHonored` | A revise the CLI answered with exit 0 sends the run back to the brief. | The person's change is dropped and the old brief is published. |

## Does my change touch the verified code?

Coverage at the sync commit (anchors survive line drift; search them with Grep). All lines are in `templates/workflow-driver/workflow-driver.sh` unless noted.

| Model action | Anchor | Lines at sync commit |
|---|---|---|
| `Approved` | `run_node()` `rn_approved`; `publish()` `approved`; `sync_base()` brief_hash compare; `approval)` case `a_approved` | 1911, 2768, 3364, 4938 |
| `Brief` | `brief)` case: `.approval = null`, `state_defer '.brief_hash` | 4749-4893 (4876, 4885) |
| `ApprovalNode` | `approval)` case (needs_human 4941, open_questions 4943, coverage gap 4945-4960, auto-policy 4964-4972, wait 4991-4996) | 4927-4998 |
| `DeliverEnter` / `DeliverSessionEnd` / `DeliverFinish` / `DeliverClose` / `DeliverLeave` | `deliver)` case (`REVISE_CLOSED` marker), `take_revise_request()`, `go()` marker removal | 5000-5038, 1343-1353 (#966 adds the marker and the last check after it) |
| `Review` | `stop_on_late_revise_request()` call, `route_review()` | 5148, 1355-1363, 2502-2550 |
| `Repair` | `repair)` case, `note_check_failure()` | 5376-5430, 2135-2156 |
| `Interrogate` (#969, optional; constants `InterrogateOn`, `MaxInterrogations`) | `interrogate_node()`, `IQ_STATE_JQ` in `route_review()` and the `ui_review)` case | added after the sync commit (anchors only) |
| `Publish` / `RemoteCI` / `Merge` / `SyncBase` | `publish()`, `remote_ci()`, `merge()`, `sync_base()` | 2756-2778, 2902-2990, 3167-3290, 3357-3460 |
| `PersonRevises*` / `ReviseRecheck` / `PersonApproves` | `revise)` command (marker, mv withdraw, `revise-request.dropped` id); `approve)` command, `record_approval()` | 6287-6346; 6362, 2377 |
| graph | `templates/implement-feature/references/feature-delivery-graph.json` `transitions`, `limits` | whole file |

Run `git diff 307a262..HEAD -- templates/workflow-driver/workflow-driver.sh templates/implement-feature/references/feature-delivery-graph.json` and check whether a hunk falls in a row above. If none does, the model still describes the code; stop here.

## Run the check

Needs a JDK (11+) and `tla2tools.jar` from the TLA+ release `v1.8.0` (`https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar`, sha256 `28db9aefb82351b746c3d87cfab58a9c82ae704ebcc9ee7544b79e68462d6f1b`). Keep the jar outside the repository and point `TLA2TOOLS` at it; without it `tla/check.sh` prints the download command and exits 2.

```bash
export TLA2TOOLS=~/.cache/tla2tools.jar
bash tla/check.sh                                 # auto approval, merge level — must pass (~3 s, 33,806 states)
bash tla/check.sh tla/FeatureRunner-human.cfg     # human approval, no merge — must pass
bash tla/check.sh tla/Finding-966-LateRevise.cfg  # #966 regression config — must pass
bash tla/check.sh --mutations                     # every line must say DETECTED (~10 s)
```

`check.sh` prints the violated property and the counterexample as one line per step: the action name and the variables it changed. For a picture, the pstack `/statechart` skill reads `tla/FeatureRunner.tla` with a config from `tla/` and `--view tla/view.mjs`; set `TLA2TOOLS` so it does not install TLC. Configs above about 500 states draw only bug paths; `tla/ChartHuman.cfg` is small enough for the whole chart.

## Mirror the code change into the model

The model does not read the code. For each touched row, change the matching action so it does what the new code does, keeping one model action per uninterrupted stretch of runner code (an agent session or a command from another shell splits a stretch). Update the line comments in `tla/FeatureRunner.tla`. Then run the four commands above. A new guard or limit gets a matching entry in `tla/FeatureRunner.mutations` (remove the guard in the model, name the property that must catch it).

## Real bug or modeling error?

For a counterexample, write its steps as runner events and replay them on the real driver with the test fixtures (`tests/lib-driver.sh`, fake `codex` in `tests/fixtures/driver/`). A step that happens in another shell during an agent session can be injected with a PATH wrapper around a command the runner calls at that point; `tla/replay/late-revise.sh` with the `tla/replay/git` wrapper is the worked example (`REPLAY_FIRE_AT=2 bash tla/replay/late-revise.sh` fires the revise CLI right after deliver's post-session check and ends with `REPRODUCED #966`). Replay scripts live under `tla/replay/`, not `tests/`, so `tests/run.sh` never picks them up as areas.

If the replay does not show the bug, treat the model as wrong: fix the action, not the property. Never weaken a property or remove it from a config to make the check pass; a real bug stays reported in a `tla/Finding-<issue>-*.cfg` and an issue.

## Fixed finding #966

`AcceptedReviseHonored` used to fail: a `revise` CLI call between deliver's post-session check and `go deliver ""` was answered with exit 0 while review dropped the request and the run published the old brief. The fix, mirrored in the model: deliver makes the marker `$RUN/revise-closed` after its checkpoint and only then checks the request a last time (`DeliverFinish` / `DeliverClose`); `go` removes the marker (`DeliverLeave`). The runner claims the request and the CLI withdraws it with `mv`, so exactly one wins. The CLI reads the marker before the state (`ReviseRecheck`); on a lost withdraw it answers exit 0 unless review moved the request to `revise-request.dropped` with the CLI's id. Review stops the run (incomplete) when a request is still there. `AcceptedReviseHonored` is in both main configs; `tla/Finding-966-LateRevise.cfg` stays as the regression config, and three mutations in `tla/FeatureRunner.mutations` cover the handshake.

## Sync commit

`307a262` (develop after the v0.124.0 release; `workflow-driver.sh` and `feature-delivery-graph.json` are unchanged since `db62755`, where the model was first built). Line numbers above are at this commit.

Move the sync commit forward only after the commands above pass (finding config excepted) and you confirmed every touched row is mirrored. Edit the "Sync commit" line and the table's line numbers in this file, the line comments in `tla/FeatureRunner.tla`, and the Codex copy `.agents/skills/feature-runner-model/SKILL.md` in the same commit.

## Not covered

Decisions (`ask`/`decisions_rewrite`), the guard allow-list gate, merge waiting for host approvals across resumes, the post-merge notify watcher, final_gate and ui_backstop, workflows other than feature, `review_delivery_go`, revise at the approval node while the runner is still running, and agent behaviour (any output is allowed). Bounds: max_repair_attempts 2, max_brief_rewrites 2, max_base_syncs 2, two person actions; the real defaults are 10/2/3.

## Credits

The method (model the code path by path with line anchors, check with TLC, prove each property can fail with mutations, replay counterexamples on the real code) is adapted from pstack's `create-formal-verification-skill` and `statechart` skills (github.com/michael-denyer/pstack-claude, MIT). See `THIRD-PARTY-LICENSES.md`.
