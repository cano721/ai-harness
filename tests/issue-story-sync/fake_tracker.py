#!/usr/bin/env python3
"""상태가 있는 가짜 issue-source.sh(#1228). 이슈 하나를 FAKE_STATE JSON에 두고 호출을 HM_STORY_SYNC_LOG에 남긴다.

state: {source, body, attachments[이름], record, fail(실패시킬 동작), fail_rc}
"""
import json
import os
import re
import sys

RECORD = re.compile(r"^<!-- ai-harness:story-sync (\{.*\}) -->\s*$", re.M)


def main():
    action, args = sys.argv[1], sys.argv[2:]
    path = os.environ["FAKE_STATE"]
    with open(path, encoding="utf-8") as fh:
        state = json.load(fh)
    with open(os.environ["HM_STORY_SYNC_LOG"], "a", encoding="utf-8") as fh:
        fh.write(" ".join([action] + [os.path.basename(a) for a in args]) + "\n")
    if state.get("fail") == action:
        sys.stderr.write("요청 실패: %s\n" % action)
        return state.get("fail_rc", 3)
    github = state["source"] == "github"
    if action == "config":
        print(json.dumps({"source": state["source"], "from": "local"}))
        return 0
    if action == "body":
        record = state.get("record")
        if github:
            found = RECORD.findall(state["body"].replace("\r\n", "\n"))
            record = json.loads(found[-1]) if found else None
        print(json.dumps({"id": "42", "source": state["source"], "url": "https://example.com/42", "body": state["body"],
                          "attachments": state["attachments"], "record": record}))
        return 0
    if action in ("attach", "set_record") and github:
        return 5
    if action == "set_body":
        with open(args[1], encoding="utf-8") as fh:
            body = fh.read()
        # Jira는 저장하며 본문을 바꾼다 — 사람의 수정으로 오인하지 않는지 본다.
        state["body"] = body if github else body.replace(" - ", " -- ").replace("\n", "\r\n")
    elif action == "attach":
        state["attachments"].append(os.path.basename(args[1]))
    elif action == "set_record":
        with open(args[1], encoding="utf-8") as fh:
            state["record"] = json.load(fh)
    else:
        return 2
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(state, fh, ensure_ascii=False)
    print("{}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
