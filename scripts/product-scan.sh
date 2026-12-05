#!/usr/bin/env bash
# 기획 저장소(kind:"product") 후보 판정용 사실 수집(#766). /harness-init §0·§1이 쓴다.
#   scan --root <dir> : {candidate, build_files[], doc_dirs[{path, md_count, samples[]}], template_candidates[]}를 JSON으로 낸다.
# 판정 기준: 빌드 파일이 0개이고, 숨김이 아닌 최상위 디렉터리 중 .md가 3개 이상(재귀)인 것이 하나라도 있으면 candidate:true.
# 후보일 뿐 kind를 정하지 않는다 — 확정은 사용자가 한다. AGENTS.md 저장 위치·이름 규칙 초안은 doc_dirs·samples만 근거로 쓴다.
# 숨김 경로·node_modules·vendor는 보지 않는다. 파일을 쓰지 않는다.
set -euo pipefail

usage() {
  printf 'usage: %s scan --root <dir>\n' "$0" >&2
  exit 2
}

[[ "${1:-}" == scan ]] || usage
shift
root=""
while (($#)); do
  case "$1" in
    --root) (($# >= 2)) || usage; root="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$root" && -d "$root" ]] || usage
root="$(cd "$root" && pwd -P)"

# 숨김·의존성 디렉터리를 건너뛰는 find. 경로는 ./ 없이 상대 경로로 낸다.
scan_find() { # base maxdepth find-tests...
  local base="$1" depth="$2"
  shift 2
  (cd "$root" && find "$base" -mindepth 1 -maxdepth "$depth" \( -name '.*' -o -name node_modules -o -name vendor \) -prune -o "$@" -print) \
    | sed 's#^\./##' | LC_ALL=C sort
}

# §1과 같은 언어·프레임워크 빌드 파일(깊이 2까지).
build_files="$(scan_find . 2 -type f \( -name 'build.gradle' -o -name 'build.gradle.kts' -o -name 'settings.gradle' -o -name 'settings.gradle.kts' \
  -o -name pom.xml -o -name package.json -o -name pyproject.toml -o -name setup.py -o -name requirements.txt -o -name go.mod \
  -o -name Cargo.toml -o -name Gemfile -o -name composer.json -o -name pubspec.yaml -o -name Podfile -o -name CMakeLists.txt \
  -o -name '*.csproj' -o -name '*.sln' \))"

doc_dirs="$(
  while IFS= read -r dir; do
    [[ -n "$dir" ]] || continue
    mds="$(scan_find "$dir" 64 -type f -name '*.md')"
    [[ -n "$mds" ]] || continue
    count="$(grep -c . <<<"$mds")"
    samples="$(awk -F/ 'NR <= 5 { print $NF }' <<<"$mds")"
    jq -cn --arg path "$dir" --argjson count "$count" --arg samples "$samples" \
      '{path: $path, md_count: $count, samples: ($samples | split("\n") | map(select(length > 0)))}'
  done <<<"$(scan_find . 1 -type d)" | jq -s '.'
)"

template_candidates="$(scan_find . 64 \( -type d -o -type f -name '*.md' \) -iname '*template*')"

jq -n --arg build "$build_files" --argjson docs "$doc_dirs" --arg templates "$template_candidates" '
  def lines: split("\n") | map(select(length > 0));
  ($build | lines) as $b
  | {candidate: (($b | length) == 0 and ($docs | any(.md_count >= 3))),
     build_files: $b,
     doc_dirs: $docs,
     template_candidates: ($templates | lines)}'
