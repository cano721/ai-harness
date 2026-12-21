---
name: product-plan
description: Start a project-local planning flow in a product (planning) repository. Use when a feature request, idea, or issue needs research, a PRD, a prototype, policy changes, and development stories; not for changing product code (use implement-feature or fix-bug in a code repository).
---

# Product Plan

This is a project adapter, not the source of project policy. Read these files in order before planning:

1. `AGENTS.md`
2. `.ai-harness/workflows/product-plan.md`
3. `.ai-harness/workflows/product-plan-graph.json`
4. The personas and `.ai-harness/docs/` files selected by the workflow

The project workflow and graph are authoritative. AGENTS.md says where each document is saved (the storage location rules), where to look first, and how files are named; `.ai-harness/docs/policy-format.md` points to the policy template.

## Steps

Follow the graph nodes in order:

1. **intake** — Restate the request, the problem it solves, and the open questions.
2. **research** — Gather facts as the explorer persona without writing: existing policies, related documents, and code facts from the linked code repositories.
3. **prd** — Draft the PRD where AGENTS.md says PRDs live.
4. **prd_approval** — Stop. A person confirms the PRD; approval mode never skips this gate.
5. **prototype** — Build the prototype the PRD calls for.
6. **persona_review** (optional) — Review the prototype as the reviewer persona from the user personas' point of view, without writing.
7. **policy_apply** — Apply the policy changes with the `policy-sync` skill.
8. **policy_approval** — Stop. A person confirms the policy changes.
9. **story** — Write the development requests with the `dev-request` skill.

These are the default skills. A planning repository can name its own skills for `policy_apply` and `story` in `product.node_skills` of `.ai-harness/harness.json` (for example `{"policy_apply": "<skill>", "story": "<skill>"}`); the graph runner uses them when it runs. A value may add arguments after the skill name — `"issue story-sync"` tells the node to use the `issue` skill with the arguments `story-sync`.

## Graph runner

The graph runner runs this workflow: `bash .ai-harness/workflows/workflow-driver.sh start --workflow plan --request "<planning request>"`. It stops at `prd_approval` and `policy_approval` whatever the approval mode; continue with `approve` in the person's own terminal (the prd node writes files before the first gate, so the runner does not take a typed `승인` with `resume` as the confirmation and says so) and send a gate back with `revise --feedback "<what to change>"`. The run never commits, pushes, or opens a pull request; `done` lists the files it changed. Use `status` to see the gate a run waits at and the artifacts to review, `stop [--run <id>]` to stop a run, and `wait [--run <id>]` to wait for a run started detached from the session. Never kill the runner by pattern (`pkill`, `killall`, `pgrep -f`).
