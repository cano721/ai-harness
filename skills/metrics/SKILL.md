---
name: metrics
description: 에이전트 사용량 리포트. 전체 집계(기간·프로젝트별 세션·토큰, 워크플로 순위, docs 읽힘, 페르소나 위임, 에러/가드 신호) 또는 세션 1개 정밀 리포트(session 모드). 조회 전용. 하네스 도입 효과·설치 전후 비교는 harness-impact.
---

# /metrics — 에이전트 사용량 리포트

`~/.ai-harness/` 데이터를 집계해 리포트를 출력한다. 프로젝트 파일·PR에는 조회 전용이며, 로컬 event cache와 harvest 대기 상태는 최신 transcript/extractor 기준으로 갱신한다 (개선 작업은 `/harvest`).

경로 표기: 아래 `$ROOT` = 이 SKILL.md가 있는 디렉토리의 두 단계 상위(플러그인 루트).

인자: `$ARGUMENTS`
- 기간: `7d` / `30d` / `90d` / `all` (기본 `30d`)
- 프로젝트명 (예: `my-service`) — 지정 시 해당 프로젝트만
- **`session [sid앞부분]`** — 세션 1개 정밀 모드 (아래 "session 모드"). sid 생략 시 현재 세션
- 예: `/metrics 7d my-service`, `/metrics all`, `/metrics session`, `/metrics session a7e2fc6f`

## session 모드 (첫 인자가 `session`일 때)

1. `$ROOT/scripts/session.sh [sid|latest]` 실행 — sid 미지정이면 `latest`. 스크립트가 Codex `CODEX_THREAD_ID` 또는 Claude session ID를 우선하고, 없을 때만 현재 프로젝트의 최신 transcript를 선택한다
2. 표를 그대로 붙이지 말고 요약: 한 줄 개요(턴·토큰·서브에이전트 토큰·주 활동) → 눈에 띄는 포인트 2~3개 (토큰 비대 원인, 컨텍스트 최대치와 그것을 채운 툴 결과·docs 상위, docs/워크플로 경유 vs 직접 편집, error·guard_block 지점). 컨텍스트 수치는 transcript의 호출별 usage와 결과 크기(UTF-8 바이트/4)로 낸 추정이며, 시스템 프롬프트·툴 정의 같은 항목별 내역은 transcript에 없어 `/context`로만 볼 수 있음을 필요하면 밝힌다
3. 진행 중 세션이면 "현재까지" 기준임을 명시

## 절차 (전체 집계 모드)

1. 데이터 갱신 + 집계:
```bash
$ROOT/scripts/backfill.sh
$ROOT/scripts/health.sh status
$ROOT/scripts/stats.sh --days <N> [--project <P>]
```
**팀 단위 집계** (사용자가 팀·여러 사람 합산을 물었을 때): 사람마다 `stats.sh [기간·--project] --export <file>`로 집계 대상을 JSON 한 파일로 내보내고, 모은 파일을 `stats.sh [기간·--project] --import <file>...`로 합친다. import는 로컬 데이터를 읽지 않고 같은 리포트에 `합친 export: N개 파일(N명분)` 줄을 붙인다. 형식이 다르거나 깨진 파일은 stderr 경고 후 건너뛰고, 유효한 파일이 없으면 exit 1. 파일 전달 수단은 사용자가 고른다. export는 화이트리스트로 비식별화한다 — 세션 id·run id는 파일 안 순번(`s1`·`r1`), project는 정규화 이름(홈 디렉터리 basename·OS 사용자명과 같으면 `(home)`), 워크플로·페르소나·MCP 이름은 이름 형태가 아니면 `?`, 편집 파일은 `*.<ext>`, Bash 명령 경로는 이름만, docs 읽힘은 `.ai-harness/` 문서만 남고, 경로·모델·오류/가드 발췌·교정 발화·Jira 이슈 키는 빠진다. 그래서 팀 리포트의 반복 오류·Jira 절은 "수집 미지원"으로 나온다.

`all`이면 `--days` 생략. 추세 언급을 위해 직전 동일 기간과 비교하고 싶으면 `--days 2N` 결과와 차분. 특정 날짜 구간은 `--since YYYY-MM-DD [--until YYYY-MM-DD]`(until 날짜 미포함). 하네스 설치 전후 비교 요청이면 `harness-impact`로 넘긴다.

프로젝트가 지정됐으면 과거 event cache도 누적량 판정에 포함하고 준비 상태를 확인한다.

```bash
$ROOT/scripts/harvest-queue.sh import --project <P>
$ROOT/scripts/harvest-queue.sh status --project <P>
$ROOT/scripts/harvest-queue.sh history --project <P>
```

`has_analysis_batch:true`이면 리포트 마지막에 묶음 생성 사유와 세션·교정·오류·차단·권한 거부 수를 요약하고 `/harvest <P>`를 안내한다. metrics에서는 `mark-reviewed`하지 않는다.

history가 있으면 `review.outcome`별 `improved`/`no-change` 횟수와 최근 summary·artifact를 짧게 보여준다. 이는 분석 묶음 수가 아니라 실제 개선 산출률이며, outcome이 없는 legacy `reviewed` 항목은 별도로 표시한다.

`health.sh status`에서 최근 `last_result`가 failure인 구성요소가 있으면 해당 시각·오류와 함께 수집 건강 경고를 표시한다. 이벤트 상세가 보관 정책으로 정리된 기간은 `rollups/` 통계가 자동 포함되며, 교정 원문은 이미 검토 완료되어 `[reviewed]`로 비식별화됐음을 명시한다.

프로젝트가 지정됐고 그 프로젝트 경로를 알면(cwd 등) **0회 문서 산출**: 해당 프로젝트 `.ai-harness/docs/**/*.md` 파일 목록과 stats의 doc_read 목록을 차집합. 단, stats의 `수집 범위`에서 `doc_read` 지원 세션만 분모로 사용하고, 지원 세션이 0개면 0회/죽은 문서 판정을 하지 않는다. 경로를 모르면 "최저 읽힘"까지만 언급.

**재작업 비율** (사용자가 재작업·후속 PR 비율을 물었거나 인자에 `rework`가 있을 때만): 이벤트 데이터가 아니라 git 머지 기록으로 잰다. 대상 저장소 경로를 모르면 사용자에게 묻는다.

```bash
$ROOT/scripts/rework.sh --repo <저장소> [--repo <저장소>]... --author <이메일 또는 이름 패턴> \
  --since <YYYY-MM-DD> --until <YYYY-MM-DD> [--window 7] [--exclude-key <설정용 키>]
```

정의: 기간 안에 머지된 PR(작성자 커밋 포함) 중, 머지 뒤 window일 안에 **같은 이슈 키로 새 PR 작업이 시작된** 비율. 시작 시각은 후속 PR이 들여온 가장 이른 커밋이라 원본 머지 전에 시작한 분할 PR은 세지 않는다. window가 아직 끝나지 않은 PR은 `pending_prs`로 분모에서 빠진다 — 이번 주 값이 비어 보이면 기간을 window만큼 앞당겨 다시 잰다. 원격 브랜치(`git fetch`)만 보므로 먼저 fetch하고, 머지되지 않은 후속 PR은 세지 못한다(과소 추정)는 점을 함께 쓴다. 기본으로 두 가지를 집계에서 뺀다 — 번호가 0으로만 된 자리표시 키(예: `ABC-0000`)의 PR(`--exclude-key`에 넣지 않아도 빠진다)과, 같은 소스 브랜치를 다른 base(hotfix·release)에 다시 머지한 PR(처음 머지만 남긴다). 뺀 건수는 결과의 `excluded.placeholder_key`·`excluded.same_branch_remerge`(merged_prs와 같은 기간·author 범위)이고, 재작업 비율을 보고할 때 0이 아니면 함께 쓴다.

같은 이슈 키의 후속이 모두 결함 수정은 아니다. 결과의 `rework[].title`·`followups[].title`(머지 커밋 본문 첫 줄)을 보고 사람이 판정한 TSV를 `--judgments <파일>`로 넘기면 보정값을 함께 낸다. 한 줄에 `repo<TAB>원본PR<TAB>후속PR<TAB>verdict<TAB>메모`, `repo`는 `by_repo`의 이름, verdict는 `defect`(앞선 PR 결함 수정)·`scope`(합의로 늘어난 범위)·`preexisting`(기존 코드 결함)·`planned`(계획된 단계 분할) 중 하나다. `#` 주석과 빈 줄은 건너뛰고, 그 밖의 verdict는 usage 오류(exit 2)다. 결과에 `judged_rework_prs`(defect이거나 판정 없는 후속이 있는 재작업)·`judged_ratio`(settled 기준)·`unjudged`(판정 없는 후속)가 붙고 `rework_ratio`는 그대로다. 판정 없는 후속은 재작업으로 남으므로, 보정값을 보고할 때 `unjudged`가 비어 있지 않으면 그 수를 함께 쓴다.

2. 원본 표를 그대로 붙이지 말고 **요약**해서 출력:

```
## 사용량 리포트 (<기간>, <범위>)

**한 줄 요약**: 세션 N개 · 턴 N · in/out 토큰 N/N (cache hit ~N%) · 서브에이전트 in/out N/N · source별 관측 범위

**어디에 썼나**: 프로젝트 상위 2~3개 + 세션/토큰 비중
**비율**: 워크플로 경유 세션 %(하네스 프로젝트의 대화형 활성 세션과 러너 실행 기준 — 러너 실행은 그래프 러너가 노드마다 띄운 1턴 세션을 run 하나로 묶은 단위이고, 비율 표의 `대화형 활성 세션`·`러너 실행 (노드 세션)` 행을 함께 옮긴다)와 워크플로 대상 세션 경유 %(그중 워크플로를 경유했거나 구현 페르소나에 위임했거나 코드 파일을 고친 세션 기준 — 조회·빌드/CI 설정·문서만 바꾼 세션 제외), 저장소 정보 활용 %(대상 세션 중 `.ai-harness/docs/`·`.ai-harness/workflows/` 문서를 읽은 세션 — 자동 로드되는 AGENTS.md·CLAUDE.md는 근거 아님) — stats `## 비율` 값을 분자/분모와 함께 그대로 옮긴다. 낮은 프로젝트 1~2개만 짚는다(프로젝트 표의 `대상 경유`·`정보 활용` 열 우선). 서브에이전트가 읽은 문서는 부모 세션의 정보 활용으로 잡히지 않는다(Claude는 `subagents/` 기록을 토큰만 합산하고, Codex는 롤아웃 파일마다 따로 추출한다. 서브에이전트 대화가 같은 파일에 `isSidechain`으로 담긴 구형 Claude transcript만 부모로 센다) — 위임만 하고 메인이 직접 읽지 않은 세션은 미활용으로 셈해 과소 추정임을 밝힌다. 재작업 비율을 쟀으면 `rework_prs/settled_prs`(pending 수)와 저장소별 상위만 덧붙인다
**뭘로 썼나**: 워크플로/커맨드 상위 3~5 + 페르소나 위임 상위 3
**러너 런**: stats `## 러너 런` 표의 `전체` 행과 런 수 상위 워크플로 1~2개 — 런 수, done·user_decision·진행 중·기타 비율, repair 중앙값, 첫 remote_ci 통과율, review 첫 라운드 blocking 비율을 분자/분모와 함께 옮긴다. `러너 런 없음`이면 한 줄로 그렇게 쓴다
**docs 활용**: 최다 읽힘 2~3개 / 관측 지원 세션 기준 0회 문서 명단. 미지원은 0회로 쓰지 않음
**컨텍스트**: 프로젝트별 시작(첫 호출 입력 — 시스템·툴·첫 턴 첨부 포함, `/context` 고정 항목 합보다 큼)·최대 중앙값, 창 대비(Codex만) — 높은 프로젝트만 짚는다. docs 컨텍스트 비용 상위(1회당 크기가 큰 문서는 분할 후보), 툴 결과 크기 상위 2~3
**신호**: error·guard_block·permission_deny·compact 합계 — 눈에 띄는 것만 코멘트
**Jira**: 언급 상위 3 이슈
```

3. 마지막에 눈에 띄는 포인트 1~3개만 짚는다 (예: "docs X 30일째 0회", "error 급증"). 근거 수치 없이 해석하지 않는다. 개선까지 원하면 `/harvest` 안내.
