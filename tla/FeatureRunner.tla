---- MODULE FeatureRunner ----
(* The graph runner of the feature workflow: one runner process walks the
   nodes of feature-delivery-graph.json, and people act on the run from other
   shells (approve, revise, resume).

   Source followed (line numbers at the sync commit in
   .claude/skills/feature-runner-model/SKILL.md):
     templates/implement-feature/references/feature-delivery-graph.json
                                                  transitions, limits
     templates/workflow-driver/workflow-driver.sh
       1343-1353  take_revise_request (mv claim, #966)
       1355-1363  stop_on_late_revise_request (was warn_late_revise_request)
       1663-1677  go: only declared transitions
       1908-1933  run_node: write node needs approval of the current brief
       2756-2778  publish: approval guard
       2902-2990  remote_ci outcomes, base_merged_outside
                  rci_base_conflict (#1367): a base conflict that kept remote CI from starting goes to sync_base
                  at any delivery level (base_conflict_ci_not_started)
       3167-3290  merge outcomes
       3357-3368  sync_base: approval guard, max_base_syncs
                  sync-base command (#1151): a done run reopens at sync_base (done -> sync_base, gate_base_conflict)
       4749-4893  brief node: new brief_hash, .approval = null (4876)
       4927-4998  approval node: human / auto-policy / rewrite / coverage
       5000-5038  deliver: revise checks before and after the session, closed marker
                  and the last check after it (#966)
       5148       review entry stops the run on a leftover revise request
       5376-5430  repair: max_repair_attempts, required checks
                  interrogate_node / route_review / ui_review: optional interrogate (#969, anchors
                  no_blocking_findings_interrogate, ui_verified_interrogate, MAX_INTERROGATIONS)
       2135-2156  note_check_failure: max_identical_repair_failures
       6287-6346  revise command (CLI from another shell): marker, mv withdraw
                  revise_from_user_decision (#1301): user_decision -> brief for a stop repair handed over
       6362       approve command, record_approval 2377

   Method adapted from pstack (github.com/michael-denyer/pstack-claude, MIT):
   create-formal-verification-skill and statechart. See THIRD-PARTY-LICENSES.md.

   One action is one stretch of runner code with no agent session and no
   other-shell write inside it. An agent session (deliver) is split into
   enter / session / post because the revise CLI can act while it runs.

   Abstractions and assumptions:
   B1  brief_hash is the brief version number: each brief node run yields a
       new hash. (The real hash covers brief.md and the checks; the brief node
       also clears .approval at 4876, so an equal hash changes nothing.)
   B2  An agent output is a free choice: brief flags, findings, check result,
       CI result, merge result.
   B3  People act only through approve / revise / resume, at most MaxHuman
       times in all. A revise at the approval node is modelled only while
       the run waits there (the runner has exited).
   B4  Not modelled: decisions (#716 ask/decisions_rewrite), the guard
       allow-list gate (same effect as needs_human: wait for a person),
       merge waiting for host approvals (runner exits, resume retries),
       post-merge notify watcher, final_gate/ui_backstop, polish/review/
       bug-fix workflows, review_delivery_go (review workflow only).
   B5  The code keeps .attempts cumulative (it names the review-N and repair-N records) and every limit
       check reads .attempts - .repair_base (REPAIRS_USED_JQ). The model keeps only that difference,
       because the cumulative number changes no transition and multiplies the states.
*)
EXTENDS Naturals

CONSTANTS AutoMode,          \* policy.approval resolves to auto (HM_APPROVAL[_REPOS])
          MergeLevel,        \* delivery level merge/deploy: remote_ci -> merge allowed
          MaxRepair,         \* limits.max_repair_attempts
          MaxBriefRewrites,  \* limits.max_brief_rewrites
          MaxBaseSyncs,      \* limits.max_base_syncs
          InterrogateOn,     \* state .interrogate.on, decided once at approval (#969; manifest interrogate always, or risky + brief mark)
          MaxInterrogations, \* limits.max_interrogations
          MaxHuman           \* environment bound on approve/revise/resume actions

Writes    == {"deliver", "repair", "publish", "sync_base"}     \* graph nodes with write: true
Terminals == {"done", "user_decision", "incomplete", "invariant_violation"}

VARIABLES
  node,          \* state.node
  status,        \* "running" | "waiting" (runner exited, waiting_approval)
  dphase,        \* deliver: "enter" | "session" | "post" | "closing" (marker made) | "leaving" (last check done)
  briefVer,      \* brief_hash (B1)
  approval,      \* .approval.brief_hash, 0 = null
  nh, oq, gap,   \* current brief: needs_human non-empty, open_questions non-empty, coverage_gap
  rewrites,      \* .brief_rewrites
  attempts,      \* .attempts - .repair_base: repairs since the last revise at a repair stop (B5)
  needsUD,       \* .needs_user_decision
  baseSyncs,     \* length(.base_syncs)
  iqRounds,      \* .interrogate.rounds (#969)
  repairStop,    \* the last history entry is repair -> user_decision (REPAIR_STOP_JQ, #1301)
  reqFile,       \* $RUN/revise-request.json exists
  closed,        \* $RUN/revise-closed exists (deliver stopped taking requests, #966)
  cli,           \* revise CLI: "idle" | "wrote" (request written, re-check pending)
  fate,          \* the CLI's request: "none" | "pending" | "taken" | "dropped" | "withdrawn"
  human,         \* people actions used (B3)
  \* history, for the properties only
  approvedVers,  \* brief versions that got an approval event (approve or auto-policy)
  autoUnsound,   \* auto-policy approved a brief with needs_human/open_questions/gap
  accepted,      \* a revise CLI returned 0 and its request is not yet applied
  wrongRevise,   \* a revise at user_decision was taken for a stop repair did not hand over
  lostRevise     \* an accepted revise request was dropped without returning to brief

vars == <<node, status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts,
          needsUD, baseSyncs, iqRounds, repairStop, wrongRevise, reqFile, closed, cli, fate, human, approvedVers, autoUnsound, accepted, lostRevise>>
Rev == <<closed, cli, fate>>
Stop == <<repairStop, wrongRevise>>

Approved == approval = briefVer /\ approval # 0     \* 1911, 2768, 3364, 4938

Init == /\ node = "discover" /\ status = "running" /\ dphase = "enter"
        /\ briefVer = 0 /\ approval = 0 /\ nh = FALSE /\ oq = FALSE /\ gap = FALSE
        /\ rewrites = 0 /\ attempts = 0 /\ needsUD = FALSE /\ baseSyncs = 0 /\ iqRounds = 0
        /\ repairStop = FALSE /\ wrongRevise = FALSE
        /\ reqFile = FALSE /\ closed = FALSE /\ cli = "idle" /\ fate = "none" /\ human = 0
        /\ approvedVers = {} /\ autoUnsound = FALSE /\ accepted = FALSE /\ lostRevise = FALSE

Run == status = "running"
Go(to) == node' = to                                   \* go(): 1663-1677
History == <<approvedVers, autoUnsound, accepted, lostRevise>>

\* ---- runner ----
Discover ==
  /\ Run /\ node = "discover" /\ Go("brief")
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

\* brief node 4749-4893: new hash, approval cleared (4876), free agent output.
Brief ==
  /\ Run /\ node = "brief"
  /\ briefVer' = briefVer + 1 /\ approval' = 0                          \* 4885, 4876
  /\ nh' \in BOOLEAN /\ oq' \in BOOLEAN /\ gap' \in BOOLEAN
  /\ \E newScreen \in BOOLEAN : Go(IF newScreen THEN "design_options" ELSE "approval")  \* 4888-4892
  /\ UNCHANGED <<status, dphase, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

DesignOptions ==
  /\ Run /\ node = "design_options"
  /\ \E drawn \in BOOLEAN : Go(IF drawn THEN "approval" ELSE "user_decision")   \* 4919-4924
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

\* approval node 4927-4998.
ApprovalNode ==
  /\ Run /\ node = "approval"
  /\ IF Approved
       THEN Go("deliver") /\ dphase' = "enter"                            \* 4988-4990
            /\ UNCHANGED <<status, rewrites, approval, approvedVers, autoUnsound>>
     ELSE IF AutoMode /\ ~nh /\ ~oq /\ gap                               \* 4944-4960
       THEN IF rewrites < MaxBriefRewrites
              THEN rewrites' = rewrites + 1 /\ Go("brief")                \* 4947-4952
                   /\ UNCHANGED <<status, dphase, approval, approvedVers, autoUnsound>>
              ELSE Go("user_decision")                                    \* 4953-4955
                   /\ UNCHANGED <<status, dphase, rewrites, approval, approvedVers, autoUnsound>>
     ELSE IF AutoMode /\ ~nh /\ ~oq /\ ~gap                              \* 4964-4972
       THEN approval' = briefVer /\ approvedVers' = approvedVers \cup {briefVer}
            /\ autoUnsound' = (autoUnsound \/ nh \/ oq \/ gap)
            /\ Go("deliver") /\ dphase' = "enter"
            /\ UNCHANGED <<status, rewrites>>
     ELSE status' = "waiting"                                             \* 4991-4996: exit 10
          /\ UNCHANGED <<node, dphase, rewrites, approval, approvedVers, autoUnsound>>
  /\ UNCHANGED <<briefVer, nh, oq, gap, attempts, needsUD, baseSyncs, reqFile, human, accepted, lostRevise, Rev, iqRounds, Stop>>

\* take_revise_request: mv claims the request (only one of runner / CLI withdraw wins),
\* feedback in, rewrites reset, back to brief. go removes the closed marker.
TakeRevise == /\ reqFile' = FALSE /\ accepted' = FALSE /\ rewrites' = 0 /\ Go("brief")
              /\ fate' = (IF fate = "pending" THEN "taken" ELSE fate) /\ closed' = FALSE

\* deliver 5000-5005: a request left before the node starts.
DeliverEnter ==
  /\ Run /\ node = "deliver" /\ dphase = "enter"
  /\ IF reqFile
       THEN TakeRevise /\ UNCHANGED <<dphase, approval, lostRevise>>
     ELSE IF ~Approved                                                    \* run_node 1925-1926
       THEN Go("invariant_violation") /\ UNCHANGED <<dphase, reqFile, accepted, rewrites, approval, lostRevise, closed, fate>>
     ELSE dphase' = "session" /\ UNCHANGED <<node, reqFile, accepted, rewrites, approval, lostRevise, closed, fate>>
  /\ UNCHANGED <<status, briefVer, nh, oq, gap, attempts, needsUD, baseSyncs, human, approvedVers, autoUnsound, cli, iqRounds, Stop>>

\* deliver 5029-5034: the session ended; a request written during it is taken.
DeliverSessionEnd ==
  /\ Run /\ node = "deliver" /\ dphase = "session"
  /\ IF reqFile
       THEN TakeRevise /\ UNCHANGED <<dphase>>
       ELSE dphase' = "post" /\ UNCHANGED <<node, reqFile, accepted, rewrites, closed, fate>>
  /\ UNCHANGED <<status, briefVer, approval, nh, oq, gap, attempts, needsUD, baseSyncs, human, approvedVers, autoUnsound, lostRevise, cli, iqRounds, Stop>>

\* deliver end: fp_now, "changed nothing" check, checkpoint (git), then the closed marker (#966).
\* After a check command fix (#1020, .command_fix) a session that changed nothing also goes on when the run
\* already made changes; changed = TRUE covers it, because the choice is free.
DeliverFinish ==
  /\ Run /\ node = "deliver" /\ dphase = "post"
  /\ \E changed \in BOOLEAN :
       IF changed THEN dphase' = "closing" /\ closed' = TRUE /\ UNCHANGED node
       ELSE Go("incomplete") /\ UNCHANGED <<dphase, closed>>
  /\ UNCHANGED <<status, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, cli, fate, iqRounds, Stop>>

\* deliver end after the marker: the last request check.
DeliverClose ==
  /\ Run /\ node = "deliver" /\ dphase = "closing"
  /\ IF reqFile  \* take_revise_request after the marker
       THEN TakeRevise /\ UNCHANGED <<dphase>>
       ELSE dphase' = "leaving" /\ UNCHANGED <<node, reqFile, accepted, rewrites, closed, fate>>
  /\ UNCHANGED <<status, briefVer, approval, nh, oq, gap, attempts, needsUD, baseSyncs, human, approvedVers, autoUnsound, lostRevise, cli, iqRounds, Stop>>

\* go deliver "" -> review, then go removes the marker. The CLI reads the marker before the state,
\* so the state write and the marker removal are one step for it.
DeliverLeave ==
  /\ Run /\ node = "deliver" /\ dphase = "leaving"
  /\ Go("review") /\ closed' = FALSE
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, cli, fate, iqRounds, Stop>>

\* review entry: a leftover request stops the run (incomplete) instead of reviewing the old brief;
\* the request is moved to revise-request.dropped. Otherwise route_review 2502-2550.
Review ==
  /\ Run /\ node = "review"
  /\ IF reqFile
       THEN /\ reqFile' = FALSE /\ accepted' = FALSE /\ lostRevise' = (lostRevise \/ accepted)
            /\ fate' = (IF fate = "pending" THEN "dropped" ELSE fate)
            /\ Go("incomplete")
       ELSE /\ \E findings \in BOOLEAN, behavior \in BOOLEAN, ui \in BOOLEAN :
                 Go(IF findings THEN "repair" ELSE IF behavior THEN "behavior_review" ELSE IF ui THEN "ui_review"
                    ELSE IF InterrogateOn /\ iqRounds < MaxInterrogations THEN "interrogate"   \* route_review: IQ_STATE_JQ run
                    ELSE "publish")
            /\ UNCHANGED <<reqFile, accepted, lostRevise, fate>>
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, human, approvedVers, autoUnsound, closed, cli, iqRounds, Stop>>

\* behavior_review (#974): read-only; drives behavior_checks, then publish (or interrogate when it is on and no ui_scenarios),
\* ui_review (when ui_scenarios), repair (blocking), or user_decision (unverified, helper missing). Same shape as UIReview.
BehaviorReview ==
  /\ Run /\ node = "behavior_review"
  /\ \E to \in {IF InterrogateOn /\ iqRounds < MaxInterrogations THEN "interrogate" ELSE "publish", "ui_review", "repair", "user_decision"} : Go(to)   \* behavior_verified[_ui_affected|_interrogate]
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

UIReview ==
  /\ Run /\ node = "ui_review"
  /\ \E to \in {IF InterrogateOn /\ iqRounds < MaxInterrogations THEN "interrogate" ELSE "publish", "repair", "user_decision"} : Go(to)   \* ui_verified[_interrogate]
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

\* interrogate (#969, optional read-only node): perspectives run in copies outside the working tree and the
\* runner reruns every finding; reproduced findings go to repair until limits.max_interrogations, a malformed
\* report or a reproduced finding in the last round goes to user_decision, none goes to publish.
Interrogate ==
  /\ Run /\ node = "interrogate"
  /\ iqRounds' = iqRounds + 1
  /\ \E verified \in BOOLEAN, malformed \in BOOLEAN :
       Go(IF malformed THEN "user_decision"
          ELSE IF verified THEN (IF iqRounds + 1 >= MaxInterrogations THEN "user_decision" ELSE "repair")
          ELSE "publish")
  /\ needsUD' = FALSE
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, baseSyncs, reqFile, human, History, Rev, Stop>>

\* repair 5376-5430, with note_check_failure 2135-2156 for the streak limit.
\* cmdErr (#1020, anchor check_command_error): the failed check's own command is wrong. It is read before attempts
\* goes up: back to brief while brief_rewrites is under the limit, else user_decision (also a --check command or a
\* graph without the edge, which ends the same way as the limit). The record comes from the last check run; a free
\* choice here covers it (B2).
Repair ==
  /\ Run /\ node = "repair"
  /\ \E cmdErr \in BOOLEAN :
     IF cmdErr /\ rewrites < MaxBriefRewrites
       THEN Go("brief") /\ rewrites' = rewrites + 1 /\ needsUD' = FALSE /\ UNCHANGED attempts
     ELSE IF cmdErr
       THEN Go("user_decision") /\ UNCHANGED <<attempts, needsUD, rewrites>>
     ELSE /\ UNCHANGED rewrites
          /\ IF needsUD \/ attempts >= MaxRepair   \* REPAIRS_USED_JQ
               THEN Go("user_decision") /\ UNCHANGED <<attempts, needsUD>>             \* 5379-5389
             ELSE IF ~Approved
               THEN Go("invariant_violation") /\ UNCHANGED <<attempts, needsUD>>       \* run_node 1925
             ELSE /\ attempts' = attempts + 1                                          \* 5391
                  /\ \E pass \in BOOLEAN, stall \in BOOLEAN :
                       IF pass THEN Go("review") /\ needsUD' = FALSE                   \* 5424-5427
                       ELSE Go("repair") /\ needsUD' = stall                           \* 5429, 2149-2150
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, baseSyncs, reqFile, human, History, Rev, iqRounds, wrongRevise>>
  /\ repairStop' = (node' = "user_decision")

Publish ==
  /\ Run /\ node = "publish"
  /\ IF ~Approved THEN Go("invariant_violation")                               \* 2777-2778
     ELSE \E ok \in BOOLEAN : Go(IF ok THEN "remote_ci" ELSE "user_decision")
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

RemoteCI ==
  /\ Run /\ node = "remote_ci"
  /\ \E to \in {"repair", "user_decision", "sync_base"} \cup                    \* sync_base: 2934, rci_base_conflict (#1367)
               (IF MergeLevel THEN {"merge"} ELSE {"done"}) :                  \* 2986-2988
       /\ Go(to)
       /\ needsUD' = IF to = "repair" THEN FALSE ELSE needsUD                    \* 2980
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

Merge ==
  /\ Run /\ node = "merge"
  /\ \E to \in {"post_merge_verify", "sync_base", "user_decision"} : Go(to)    \* 3287-3290
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

SyncBase ==
  /\ Run /\ node = "sync_base"
  /\ IF ~Approved THEN Go("invariant_violation") /\ UNCHANGED baseSyncs         \* 3364-3365
     ELSE IF baseSyncs >= MaxBaseSyncs THEN Go("user_decision") /\ UNCHANGED baseSyncs  \* 3366-3368
     ELSE baseSyncs' = baseSyncs + 1 /\ \E ok \in BOOLEAN : Go(IF ok THEN "remote_ci" ELSE "user_decision")
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, reqFile, human, History, Rev, iqRounds, Stop>>

PostMerge ==
  /\ Run /\ node = "post_merge_verify"
  /\ \E to \in {"done", "user_decision"} : Go(to)
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, human, History, Rev, iqRounds, Stop>>

Runner == Discover \/ Brief \/ DesignOptions \/ ApprovalNode \/ DeliverEnter \/ DeliverSessionEnd \/ DeliverFinish
          \/ DeliverClose \/ DeliverLeave \/ Review \/ BehaviorReview \/ UIReview \/ Interrogate \/ Repair \/ Publish \/ RemoteCI \/ Merge \/ SyncBase \/ PostMerge

\* ---- people, from another shell ----
\* approve + resume: the transcript/terminal approval is recorded for the current hash (2377-2380).
PersonApproves ==
  /\ status = "waiting" /\ node = "approval" /\ human < MaxHuman
  /\ human' = human + 1 /\ status' = "running"
  /\ approval' = briefVer /\ approvedVers' = approvedVers \cup {briefVer}
  /\ UNCHANGED <<node, dphase, briefVer, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, autoUnsound, accepted, lostRevise, Rev, iqRounds, Stop>>

\* revise at the approval node while waiting: 6290-6291, 6343-6344.
PersonRevisesAtApproval ==
  /\ status = "waiting" /\ node = "approval" /\ human < MaxHuman
  /\ human' = human + 1 /\ status' = "running" /\ rewrites' = 0 /\ Go("brief")
  /\ UNCHANGED <<dphase, briefVer, approval, nh, oq, gap, attempts, needsUD, baseSyncs, reqFile, History, Rev, iqRounds, Stop>>

\* revise at user_decision (#1301, anchor revise_from_user_decision): only a stop repair handed over
\* (repair limit, product decision, wrong check command). The repair record is cleared, the limit
\* counts from here (.repair_base, B5); the brief node clears the approval, so the gate is passed again.
PersonRevisesAtRepairStop ==
  /\ Run /\ node = "user_decision" /\ human < MaxHuman
  /\ repairStop                                   \* rv_repair_stop
  /\ human' = human + 1 /\ rewrites' = 0 /\ needsUD' = FALSE /\ Go("brief")
  /\ attempts' = 0 /\ repairStop' = FALSE /\ wrongRevise' = (wrongRevise \/ ~repairStop)
  /\ UNCHANGED <<status, dphase, briefVer, approval, nh, oq, gap, baseSyncs, reqFile, History, Rev, iqRounds>>

\* revise while deliver runs (revise command, brief_revised branch): the CLI writes the request file.
PersonRevisesDuringDeliver ==
  /\ Run /\ node = "deliver" /\ human < MaxHuman /\ cli = "idle"
  /\ human' = human + 1 /\ reqFile' = TRUE /\ cli' = "wrote" /\ fate' = "pending"
  /\ UNCHANGED <<node, status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, approvedVers, autoUnsound, accepted, lostRevise, closed, iqRounds, Stop>>

\* The same CLI re-checks: the closed marker first, then node/status. Still deliver/running without the
\* marker: exit 0. Otherwise it withdraws the request with mv; if the runner already claimed it, exit 0
\* (it returns to the brief) unless review moved it to revise-request.dropped (same id: exit 2).
\* Reading the marker before the state makes go + marker removal one step here.
ReviseRecheck ==
  /\ cli = "wrote" /\ cli' = "idle"
  /\ IF Run /\ node = "deliver" /\ ~closed
       THEN IF fate = "pending" THEN accepted' = TRUE /\ UNCHANGED <<reqFile, fate, lostRevise>>
            ELSE lostRevise' = (lostRevise \/ fate = "dropped") /\ UNCHANGED <<reqFile, fate, accepted>>
     ELSE IF reqFile
       THEN reqFile' = FALSE /\ fate' = "withdrawn" /\ UNCHANGED <<accepted, lostRevise>>
     ELSE UNCHANGED <<reqFile, fate, accepted, lostRevise>>  \* taken: honored; dropped: id match, exit 2
  /\ UNCHANGED <<node, status, dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, human, approvedVers, autoUnsound, closed, iqRounds, Stop>>

\* sync-base command (#1151, another shell: the issue-auto merge gate saw a base conflict on the pushed PR).
\* Only a done run with an approved brief is admitted; it reopens at sync_base, whose rules (approval guard,
\* max_base_syncs) are unchanged. Counted against MaxHuman like the other outside actions.
GateReopensSyncBase ==
  /\ node = "done" /\ Approved /\ human < MaxHuman
  /\ human' = human + 1 /\ status' = "running" /\ Go("sync_base")
  /\ UNCHANGED <<dphase, briefVer, approval, nh, oq, gap, rewrites, attempts, needsUD, baseSyncs, reqFile, History, Rev, iqRounds, Stop>>

People == PersonApproves \/ PersonRevisesAtApproval \/ PersonRevisesAtRepairStop \/ PersonRevisesDuringDeliver \/ ReviseRecheck \/ GateReopensSyncBase

\* A finished or waiting run stays put (no TLC deadlock on valid end states).
Ended == node \in Terminals \/ status = "waiting"
Halt == Ended /\ UNCHANGED vars

Next == Runner \/ People \/ Halt
Spec == Init /\ [][Next]_vars /\ WF_vars(Runner)

\* ---- properties ----
TypeOK == /\ node \in {"discover", "brief", "design_options", "approval", "deliver", "review", "behavior_review", "ui_review", "interrogate",
                       "repair", "publish", "remote_ci", "merge", "sync_base", "post_merge_verify"} \cup Terminals
          /\ status \in {"running", "waiting"} /\ dphase \in {"enter", "session", "post", "closing", "leaving"}
          /\ closed \in BOOLEAN /\ cli \in {"idle", "wrote"} /\ fate \in {"none", "pending", "taken", "dropped", "withdrawn"}

\* (a) A write node only runs for a brief that got an approval event.
WriteOnlyAfterApproval == (Run /\ node \in Writes) => briefVer \in approvedVers
\* (a) auto-policy approves only a brief with nothing for a person and full coverage.
AutoApprovalSound == ~autoUnsound
\* (a) revise reopens user_decision only when repair handed the run over (#1301).
ReviseOnlyAtRepairStop == ~wrongRevise
\* (b) counters stay within graph limits. Repairs count from the last revise at a repair stop (#1301).
WithinLimits == attempts <= MaxRepair /\ rewrites <= MaxBriefRewrites /\ baseSyncs <= MaxBaseSyncs /\ iqRounds <= MaxInterrogations
\* (c) A revise the CLI accepted is never dropped: the run goes back to the brief.
\* #966 fixed by the closed marker and the mv claim / withdraw.
AcceptedReviseHonored == ~lostRevise

\* (b) The runner process never runs forever: every running stretch ends.
RunnerStops == [](Run => <>(~Run \/ node \in Terminals))
====
