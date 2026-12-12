# Runner control

How to stop, wait for, resume, and check on a graph runner run (`.ai-harness/workflows/workflow-driver.sh`). Every workflow entry point points here; read this file before you stop or wait for a run.

## Stop

To stop a running run, use only `bash .ai-harness/workflows/workflow-driver.sh stop [--run <id>] [--reason "<why>"]`: it ends just the processes that run recorded (the runner and its node session group, TERM then KILL after 5 seconds) and records `stopped` with the node, time, and reason. Never kill the runner or agent sessions by pattern (`pkill`, `killall`, `pgrep -f`); the same pattern matches other runs and sessions on the machine.

## Wait

When you start the runner detached from the session (nohup and the like), wait for its end with `bash .ai-harness/workflows/workflow-driver.sh wait [--run <id>]` (run it with the tool's background run to get the completion notice): it prints one line `run <id> · <status> · <message>` and exits with the run's code (124 when `--timeout <seconds>` passes first). Do not wait with `pgrep -f` or a command-line pattern — the watching command itself and other runs match the same pattern.

## Resume

`status` shows a stopped run and a run cut off outside the runner (`stale`); continue either with `resume`. `resume`, `approve`, and `revise` refuse a run whose runner is still alive (exit 2).

## Abandon

To end a run that will not be continued, use `bash .ai-harness/workflows/workflow-driver.sh abandon [--run <id>] [--reason "<why>"]`: it marks the run `abandoned` and records the node, time, previous status, and reason (`manual` when `--reason` is left out) in the state and history, without calling an agent or touching the repository. It refuses (exit 2) a run whose runner or node process group is alive (stop it first), a finished or already abandoned run, and an explicit empty `--reason ""`. With the issue watch queue on, each round also abandons stopped runs whose issue is closed (`issue_closed`), finished release runs (`release_published`), and older runs of the same issue (`superseded by <id>`).

## Check progress

To check progress from another worktree or session, `bash .ai-harness/workflows/workflow-driver.sh ps` lists the runs of every repository on this machine (add `--all` for finished ones) with node, elapsed time, last progress line, and whether the runner is alive. For a progress check that ends, use `watch --once [--lines N]` (the last N progress lines, 50 by default) instead of `watch`, which follows until Ctrl+C. To judge whether a running run is stuck, read `status`: it shows how long the node and the last progress line are, and a `quiet:` line when a live runner wrote no progress line for `HM_RUN_QUIET_MINUTES` (10 by default).
