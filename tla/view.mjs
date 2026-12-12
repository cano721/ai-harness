const label = {
  discover: "Discover", brief: "Writing brief", design_options: "Drawing design options",
  approval: "Approval", review: "Review", ui_review: "UI review", repair: "Repair", publish: "Publish (PR)",
  remote_ci: "Remote CI", merge: "Merge", sync_base: "Sync base", post_merge_verify: "Post-merge verify",
  done: "Done", user_decision: "Person decides", incomplete: "Incomplete", invariant_violation: "Guard stop",
};
export const title = "feature runner — approval, revise, loops";
export const state = (v) => {
  if (v.node === "approval") return v.status === "waiting" ? "Waiting for a person" : "Approval";
  if (v.node === "deliver") {
    const p = { enter: "Deliver starting", session: "Deliver session", post: "Deliver wrapping up" }[v.dphase];
    return v.reqFile ? `${p}, revise pending` : p;
  }
  return label[v.node] ?? v.node;
};
export const group = (v) => (["deliver", "repair", "publish", "sync_base"].includes(v.node) ? "write" : "read");
export const colors = { write: "orange", read: "blue" };
const act = {
  Discover: "discover runs", Brief: "agent writes brief", DesignOptions: "options drawn or not",
  ApprovalNode: "runner judges approval", DeliverEnter: "deliver starts", DeliverSessionEnd: "session ends",
  DeliverFinish: "checkpoint and move on", Review: "review verdict", BehaviorReview: "behavior verdict", UIReview: "UI verdict", Repair: "repair round",
  Publish: "push and open PR", RemoteCI: "CI result", Merge: "merge result", SyncBase: "merge base and push",
  PostMerge: "post-merge checks", PersonApproves: "person approves", PersonRevisesAtApproval: "person revises",
  PersonRevisesDuringDeliver: "person runs revise (CLI says accepted)",
};
export const step = (a, from, to) => act[a] ?? a;
