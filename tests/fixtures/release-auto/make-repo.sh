#!/usr/bin/env bash
# 릴리스 판정 테스트용 저장소를 만든다: make-repo.sh <폴더>
#   <폴더>/origin.git   bare 원격 — main·develop, 태그 v1.0.0·v1.1.0
#   <폴더>/acme         사용자 체크아웃(project_id acme, 태그 방식 릴리스)
#   <폴더>/repos.jsonl  저장소 목록. HM_RELEASE_AUTO_REPOS_CMD="cat <폴더>/repos.jsonl"로 쓴다
# v1.1.0은 조각(11·12)을 지운 릴리스 커밋(2026-11-10T00:00:00Z)이 main에 병합된 것이고, main → develop 동기화는 하지 않았다.
# develop에는 그 뒤 변경 하나(#21, 조각 21-c.md)가 있다. 실제 네트워크·사용자 설정은 쓰지 않는다.
set -euo pipefail
dir="${1:?usage: make-repo.sh <dir>}"
mkdir -p "$dir"
dir="$(cd "$dir" && pwd -P)"
r="$dir/acme"
at() { export GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1"; }
g() { git -C "$r" "$@"; }
frag() { # 파일 소제목 항목
  mkdir -p "$r/changelog.d"
  printf '### %s\n\n- **%s** (#%s)\n' "$2" "$3" "${1%%-*}" >"$r/changelog.d/$1"
}
commit() { g add -A; g commit -q -m "$1"; }
release() { # 버전 시각
  g checkout -q -b "release/$1" develop
  rm -rf "$r/changelog.d"
  printf '# Changelog\n\n## Unreleased\n\n## %s\n' "$1" >"$r/CHANGELOG.md"
  at "$2"; commit "chore: release $1"
  g checkout -q main
  g merge -q --no-ff -m "Merge release $1" "release/$1"
  g tag "$1"
  g branch -q -D "release/$1"
  g checkout -q develop
}
git init -q --bare "$dir/origin.git"
git init -q "$r"
g config user.email test@example.com
g config user.name test
g config commit.gpgsign false
g config tag.gpgsign false
g checkout -q -b main
at 2026-11-01T00:00:00Z
mkdir -p "$r/.ai-harness"
printf '%s\n' '{"project_id":"acme","base_branch":"develop","release_policy":{"flow":"tag","base":"main","source":"develop","tag_prefix":"v"}}' >"$r/.ai-harness/harness.json"
printf '# Changelog\n\n## Unreleased\n' >"$r/CHANGELOG.md"
echo one >"$r/app.txt"
commit "chore: init"
g checkout -q -b develop
echo two >>"$r/app.txt"; frag 10-start.md "새 기능" "시작"; at 2026-11-02T00:00:00Z; commit "feat: start (#10)"
release v1.0.0 2026-11-03T00:00:00Z
g merge -q -m "Merge main into develop" main
echo three >>"$r/app.txt"; frag 11-a.md "새 기능" "내보내기"; at 2026-11-05T00:00:00Z; commit "feat: export (#11)"
echo four >>"$r/app.txt"; frag 12-b.md "버그 수정" "저장 오류"; at 2026-11-06T00:00:00Z; commit "fix: save (#12)"
release v1.1.0 2026-11-10T00:00:00Z
echo five >>"$r/app.txt"; frag 21-c.md "새 기능" "가져오기"; at 2026-11-12T00:00:00Z; commit "feat: import (#21)"
g remote add origin "$dir/origin.git"
g push -q origin main develop --tags
g fetch -q origin
jq -cn --arg repo "$r" --argjson m "$(cat "$r/.ai-harness/harness.json")" '{repo: $repo, project: "acme", base: "origin/develop", manifest: $m}' >"$dir/repos.jsonl"
