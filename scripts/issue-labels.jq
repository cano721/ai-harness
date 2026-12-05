# 이슈 소스 라벨 설정(#777)의 형식 규칙·실효 값. harness-manifest.sh validate(manifest issue_source)와
# issue-source.sh load_config(이긴 설정: 개인 로컬·manifest), issue-auto.sh(적용 값 보이기)가 같은 정의를 쓴다.
#   exclude_labels·priority_labels: 문자열 배열, 원소는 비어 있지 않고 쉼표 없음(gh --add-label이 쉼표로 나눈다). []은 끔
#   state_labels: {<상태>: <라벨>}. 키는 8개 상태, 값은 같은 형식, 실효 매핑끼리 겹치지 않고 제어 라벨(<prefix>auto|skip|retry)과 다르다
def il_states: ["queued", "working", "pr-open", "done", "needs-info", "needs-decision", "needs-review", "failed"];
def il_default_exclude: ["in-progress", "in-review", "blocked", "needs-human"];
def il_default_priority: ["priority:high"];
def il_label_ok: type == "string" and length > 0 and (contains(",") | not);
# 상태·제어 라벨 접두어: state_label_prefix가 비어 있으면 Jira는 harness-, 그 밖은 harness:.
def il_prefix: ((.state_label_prefix // "") | tostring) as $x
  | if $x != "" then $x elif .source == "jira" then "harness-" else "harness:" end;
# 실효 상태 라벨 매핑(8개 모두). 지정하지 않은 상태는 <prefix><상태>.
def il_state_map: il_prefix as $p | ((.state_labels // {}) | if type == "object" then . else {} end) as $m
  | [il_states[] | {key: ., value: ($m[.] // ($p + .))}] | from_entries;
def il_settings: {exclude_labels: (.exclude_labels // il_default_exclude), priority_labels: (.priority_labels // il_default_priority),
  state_labels: il_state_map};
# 입력: issue_source 객체 → ["issue_source.<키>: <이유>"]
def il_violations:
  if type != "object" then [] else
  il_prefix as $p
  | [ ("exclude_labels", "priority_labels") as $k
      | select(has($k)) | .[$k] as $v
      | if ($v | type) != "array" then "issue_source.\($k): must be an array of label strings (got \($v | tojson))"
        else $v[] | select(il_label_ok | not) | "issue_source.\($k): invalid entry \(tojson) (non-empty string without commas)" end ]
  + (if has("state_labels") | not then []
     elif (.state_labels | type) != "object" then ["issue_source.state_labels: must be an object {<state>: <label>} (got \(.state_labels | tojson))"]
     else .state_labels as $m
       | [ ($m | keys_unsorted[] | select(IN(il_states[]) | not)
            | "issue_source.state_labels: unknown state \(tojson) (allowed: \(il_states | join(" ")))"),
           ($m | to_entries[] | select(.value | il_label_ok | not)
            | "issue_source.state_labels: invalid label for \(.key): \(.value | tojson) (non-empty string without commas)"),
           ($m | to_entries[] | select(.value as $v | any(("auto", "skip", "retry"); $p + . == $v))
            | "issue_source.state_labels: label for \(.key) \(.value | tojson) is a control label"),
           ([il_state_map | to_entries[] | .value] | group_by(.) | map(select(length > 1) | .[0])[]
            | "issue_source.state_labels: duplicate label \(tojson) (each state needs its own label)") ]
     end)
  end;
