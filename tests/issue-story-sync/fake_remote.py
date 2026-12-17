"""실제 scripts/issue-source.sh 아래에 두는 상태가 있는 가짜 gh·HTTP(#1228). 요청을 REMOTE_LOG에 남긴다.

    fake_remote.py gh <gh 인자...>          fake_remote.py http <METHOD> <URL> [<body>|@<파일>]
"""
import json
import os
import sys


def main():
    kind, args = sys.argv[1], sys.argv[2:]
    path = os.environ["REMOTE_STATE"]
    with open(path, encoding="utf-8") as fh:
        state = json.load(fh)
    with open(os.environ["REMOTE_LOG"], "a", encoding="utf-8") as fh:
        fh.write(json.dumps([kind] + args, ensure_ascii=False) + "\n")
    out = ""
    if kind == "gh":
        if args[:2] == ["issue", "view"]:
            out = json.dumps({"number": 42, "url": "https://github.com/acme/svc/issues/42", "body": state["body"]})
        elif args[:2] == ["issue", "edit"]:
            with open(args[args.index("--body-file") + 1], encoding="utf-8") as fh:
                state["body"] = fh.read()
        else:
            return 9
    else:
        method, url = args[0], args[1]
        if method == "GET" and "/rest/api/2/issue/ABC-1?" in url:
            out = json.dumps({"key": "ABC-1", "fields": {"description": state["body"] or None, "attachment": [
                {"id": str(i), "filename": n} for i, n in enumerate(state["attachments"])]},
                "properties": {"ai-harness.story-sync": state["record"]} if state["record"] else {}})
        elif method == "POST" and url.endswith("/issue/ABC-1/attachments"):
            state["attachments"].append(os.path.basename(args[2][1:]))
            out = json.dumps([{"id": "7", "filename": state["attachments"][-1]}])
        elif method == "PUT" and url.endswith("/rest/api/2/issue/ABC-1"):
            state["body"] = json.loads(args[2])["fields"]["description"].replace("\n", "\r\n")
        elif method == "PUT" and url.endswith("/issue/ABC-1/properties/ai-harness.story-sync"):
            state["record"] = json.loads(args[2])
        else:
            return 9
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(state, fh, ensure_ascii=False)
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
