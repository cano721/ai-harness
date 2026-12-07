# 하네스 문서 읽기 판정 — Claude(extract-claude.jq)·Codex(extract-codex.sh) 추출기 공용.
# 두 어댑터가 규칙을 따로 들고 있으면 한쪽만 고쳐져 doc_read(워크플로 경유율·하네스 프로젝트 판정)가 갈라진다(#139).

# 경로 하나 → 정규화된 하네스 문서 대상(.ai-harness/…, AGENTS.md, CLAUDE.md). 하네스 문서가 아니면 empty.
def harness_doc_target:
  select(test("\\.ai-harness/|(^|/)AGENTS\\.md$|(^|/)CLAUDE\\.md$"))
  | if test("\\.ai-harness/") then ".ai-harness/" + (split(".ai-harness/")[1])
    elif endswith("AGENTS.md") then "AGENTS.md"
    else "CLAUDE.md" end;

# 셸 명령 문자열 하나 → 읽은 하네스 문서 대상 목록.
# 읽기 명령으로 시작하는 구간의 경로만 센다. 검색(grep·rg)·리다이렉트·heredoc·sed in-place(쓰기)는 읽음이 아니다 —
# `cat > doc.md <<EOF`나 `sed -e … -i workflow.md`를 읽음으로 세면 워크플로 경유가 부풀려진다.
# sed in-place는 구간 어디든 공백 뒤 i가 든 짧은 플래그 묶음(-i, -i.bak, -i'', -ie)이나 --in-place면 쓰기로 본다.
def doc_paths_from_command:
  [ splits("&&|\\|\\||[;|\\n]") | sub("^\\s+"; "")
    | select(test("^(cat|sed|head|tail|nl|awk|less|more|bat)\\s"))
    | select(test("^sed\\s") and test("\\s(-[A-Za-z]*i\\S*|--in-place(=\\S*)?)(\\s|$)") | not)
    | gsub("(>>?|<<-?)\\s*['\"]?[^\\s'\"]+['\"]?"; " ")
    | match("[^\\s'\"<>]*(\\.ai-harness/[^\\s'\"<>|;&]+|AGENTS\\.md|CLAUDE\\.md)"; "g").string
    | harness_doc_target ];
