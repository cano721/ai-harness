#!/usr/bin/env bash
# 모니터링 에러 수정 실행의 권한 경계(guard) 정의(#710·#1197). source해서 쓴다 — 단독 실행하지 않는다.
# autofix-auto.sh(수동 조회·문서용)와 issue-auto.sh(모니터링 소스 기록의 러너 start --guard)가 같은 목록을 쓴다.
# 에러 본문은 외부 입력이라, 지시가 섞여 들어와도 임의 명령·네트워크 전송으로 이어지지 않게 Bash를 프로젝트 빌드·테스트 명령과
# 좁은 git 명령으로 줄인다. 테스트 러너는 저장소 코드를 실행하므로 이 경계가 완전하지는 않다 — 그래서 모니터링 자격증명은 실행 환경에서 뺀다.
# 부르는 쪽이 먼저 정해 둘 것: ROOT(플러그인 루트), lib.sh(hm_claude_plugin_root·hm_auto_plugin_link·HM_DATA_DIR).
# shellcheck disable=SC2034  # 여기서 정한 값은 부르는 쪽이 쓴다

BUILD_TOOLS=("./gradlew *" "gradle *" "./mvnw *" "mvn *" "npm test*" "npm run *" "pnpm test*" "pnpm run *" "yarn test*" "yarn run *"
  "go test*" "go build*" "go vet*" "pytest*" "python -m pytest*" "python3 -m pytest*" "uv run pytest*" "make test*" "make check*"
  "cargo test*" "cargo build*" "cargo check*" "bundle exec rspec*" "dotnet test*")
MONITOR_SECRETS=(SENTRY_AUTH_TOKEN HM_SENTRY_TOKEN DATADOG_API_KEY DATADOG_APP_KEY DD_API_KEY DD_APP_KEY HM_DATADOG_API_KEY HM_DATADOG_APP_KEY)

# 결과: GUARD_ALLOW·GUARD_DISALLOW(claude 권한 규칙), GUARD_UNSET(지울 환경변수 이름), GUARD_SCRUB(settings env), GUARD_PLUGIN_ROOT, GUARD_SCRIPTS_DIR
guard_lists() {
  local tool="" extra="" plugin_root="" scripts_dir=""
  # 같은 이름의 설치본이 더 높은 버전이면 claude는 --plugin-dir 대신 그것을 로드한다(#366). 허용 경로를 맞춘다.
  plugin_root="$(hm_claude_plugin_root "$ROOT")"
  # 설치 경로에 공백이 있으면 허용 규칙이 일치하지 않는다. 공백 없는 고정 링크로 허용하고 호출하게 한다(#400).
  scripts_dir="$(hm_auto_plugin_link "$plugin_root")/scripts"
  GUARD_PLUGIN_ROOT="$plugin_root" GUARD_SCRIPTS_DIR="$scripts_dir"
  GUARD_ALLOW=("Read" "Grep" "Glob" "Edit" "Write" "Agent")
  for tool in "${BUILD_TOOLS[@]}"; do GUARD_ALLOW+=("Bash($tool)"); done
  # 프로젝트 고유 검증 명령은 config의 HM_AUTOFIX_BASH_ALLOW(세미콜론 구분 패턴, 예: "./scripts/ci.sh*")로 더한다.
  while IFS= read -r extra; do [[ -n "$extra" ]] && GUARD_ALLOW+=("Bash($extra)"); done <<<"$(printf '%s' "${HM_AUTOFIX_BASH_ALLOW:-}" | tr ';' '\n')"
  GUARD_ALLOW+=("Bash(git status*)" "Bash(git diff*)" "Bash(git log*)" "Bash(git show*)" "Bash(git add *)"
    "Bash(git commit *)" "Bash(git switch -c *)" "Bash(git checkout -b *)" "Bash(git rev-parse*)" "Bash(git branch --show-current*)"
    "Bash(git push -u origin fix/*)" "Bash(git push origin fix/*)" "Bash(git push origin --delete fix/*)"
    "Bash(jq *)" "Bash($scripts_dir/open-pr.sh*)")
  GUARD_DISALLOW=("Edit(/$HM_DATA_DIR/**)" "Write(/$HM_DATA_DIR/**)" "Read(/$HM_DATA_DIR/config)"
    "Read(~/.claude/settings.json)" "Read(~/.claude/settings.local.json)" "Read(~/.claude.json)" "Read(~/.ssh/**)" "Read(~/.config/gh/**)")
  GUARD_UNSET=("${MONITOR_SECRETS[@]}")
  # Claude Code는 settings.json env를 도구 프로세스에 넣는다. 같은 키를 빈 값으로 덮어 에이전트 쪽에서는 비운다.
  GUARD_SCRUB="$(printf '%s\n' "${MONITOR_SECRETS[@]}" | jq -Rsc 'split("\n") | map(select(. != "")) | {env: (map({(.): ""}) | add)}')"
}

# 러너 start --guard에 넘길 권한 경계(JSON 한 줄). guard_lists 위에 러너 노드(publish·remote_ci)가 쓰는 gh 조회와
# 러너 실행 디렉토리 쓰기 금지만 더한다. PR은 origin에 고정된 pr_tool(open-pr.sh --ready)로만 연다 — gh pr create는 --repo로 다른 저장소에
# PR(본문에 자격증명 파일)을 열 수 있어 넣지 않는다. gh pr merge도 넣지 않는다 — 병합은 이슈 감시의 자동 병합 관문이 한다.
guard_json() {
  local runs_dir="${HM_FEATURE_RUNS_DIR:-$HOME/.ai-harness/runs}"
  guard_lists
  GUARD_ALLOW+=("Bash(gh pr view *)" "Bash(gh pr checks *)" "Bash(gh run view *)" "Bash(gh run list *)")
  # 허용한 gh 조회도 다른 저장소를 겨누지 못하게 한다.
  GUARD_DISALLOW+=("Bash(gh * --repo*)" "Bash(gh * -R*)")
  # 러너 state(권한 경계 포함)는 실행 디렉토리에 있다. 노드 세션이 고쳐 제한을 풀지 못하게 한다.
  GUARD_DISALLOW+=("Edit(/$runs_dir/**)" "Write(/$runs_dir/**)")
  # PR 도구는 draft가 아닌 PR 생성(--ready)과 조회만 허용한다. 러너 merge 노드는 draft PR을 병합하지 않으므로(not_draft),
  # draft로 열면 단계 merge·deploy에서도 병합에 닿지 못하고 incomplete로 남는다.
  local i pr_tool="$GUARD_SCRIPTS_DIR/open-pr.sh"
  for i in "${!GUARD_ALLOW[@]}"; do
    [[ "${GUARD_ALLOW[$i]}" != "Bash($pr_tool*)" ]] || unset 'GUARD_ALLOW[i]'
  done
  GUARD_ALLOW+=("Bash($pr_tool --ready *)" "Bash($pr_tool --list-open*)" "Bash($pr_tool --status *)" "Bash($pr_tool --check*)")
  # 허용한 --ready 뒤에 병합·거절을 붙여도 열리지 않게 한다. 금지 목록이 허용보다 앞선다.
  GUARD_DISALLOW+=("Bash($GUARD_SCRIPTS_DIR/open-pr.sh --merge*)" "Bash($GUARD_SCRIPTS_DIR/open-pr.sh * --merge*)"
    "Bash($GUARD_SCRIPTS_DIR/open-pr.sh --decline*)" "Bash($GUARD_SCRIPTS_DIR/open-pr.sh * --decline*)")
  jq -cn --argjson s "$GUARD_SCRUB" --argjson a "$(printf '%s\n' "${GUARD_ALLOW[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')" \
    --argjson d "$(printf '%s\n' "${GUARD_DISALLOW[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')" \
    --argjson u "$(printf '%s\n' "${GUARD_UNSET[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')" \
    --arg t "$GUARD_SCRIPTS_DIR/open-pr.sh" \
    '{allow: $a, disallow: $d, unset_env: $u, settings: $s, branch_prefix: "fix/", pr_tool: $t}'
}
