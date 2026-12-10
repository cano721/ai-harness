"""TLC 출력에서 위반 속성과 반례를 action 이름 + 바뀐 변수로 줄여 보인다."""
import re, sys
txt = sys.stdin.read()
for l in txt.splitlines():
    if l.startswith(("Error: Invariant", "Error: Temporal", "Model checking completed", "Error: Successor", "Error: Deadlock")) or "distinct states found" in l or l.startswith("Finished in"):
        print(l)
prev = {}
for m in re.finditer(r"State (\d+): <([^ >]+)[^>]*>\n((?:/\\ .*\n)+)|State (\d+): (Stuttering|Back to state[^\n]*)", txt):
    if m.group(4):
        print(f"  {m.group(4)}. {m.group(5)}"); continue
    cur = dict(re.findall(r"/\\ (\w+) = (.*)", m.group(3)))
    diff = {k: v for k, v in cur.items() if prev.get(k) != v}
    keep = ("node", "status", "dphase", "briefVer", "approval", "reqFile", "accepted", "lostRevise", "attempts", "rewrites", "baseSyncs", "needsUD", "nh", "oq", "gap", "approvedVers", "autoUnsound")
    print(f"  {m.group(1)}. {m.group(2)}: " + ", ".join(f"{k}={diff[k]}" for k in keep if k in diff))
    prev = cur
