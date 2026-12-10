"""FeatureRunner.mutations의 각 mutation을 임시 사본에 적용해 TLC를 돌리고, 지정 속성이 깨지는지 본다.
bash tla/check.sh --mutations [-v]로 부른다(TLA2TOOLS 확인은 check.sh가 한다)."""
import os, re, shutil, subprocess, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
jar = os.environ.get("TLA2TOOLS") or sys.exit("mutate.py: TLA2TOOLS is not set; run bash tla/check.sh --mutations")
spec = open(os.path.join(here, "FeatureRunner.tla")).read()
blocks = re.split(r"\n(?=mutation )", open(os.path.join(here, "FeatureRunner.mutations")).read())
bad = 0
for b in blocks:
    if not b.startswith("mutation "):
        continue
    lines = b.strip().splitlines()
    name = lines[0][9:]
    cfg = next(l[4:] for l in lines if l.startswith("cfg "))
    prop = next(l[8:] for l in lines if l.startswith("detects "))
    pairs = [(lines[i][2:], lines[i + 1][2:]) for i in range(len(lines)) if lines[i].startswith("- ")]
    s = spec
    for old, new in pairs:
        if s.count(old) != 1:
            print(f"BROKEN    {name}: '{old}' matches {s.count(old)} times"); bad += 1; break
        s = s.replace(old, new)
    else:
        d = tempfile.mkdtemp()
        open(os.path.join(d, "FeatureRunner.tla"), "w").write(s)
        shutil.copy(os.path.join(here, cfg), d)
        out = subprocess.run(["java", "-XX:+UseParallelGC", "-cp", jar, "tlc2.TLC", "-noGenerateSpecTE", "-workers", "1", "-metadir", os.path.join(d, "m"),
                              "-config", cfg, "FeatureRunner"], cwd=d, capture_output=True, text=True).stdout
        hit = re.search(r"Error: (?:Invariant|Temporal property) (\w+) (?:is|was) violated", out)
        got = hit.group(1) if hit else ("PARSE/ERROR" if "Error" in out or "error" in out else None)
        ok = got == prop
        bad += not ok
        print(f"{'DETECTED ' if ok else 'MISSED   '} {name} -> {got or 'no violation'} (want {prop})")
        if "-v" in sys.argv and hit:
            print(subprocess.run([sys.executable, "-I", os.path.join(here, "summarize.py")], input=out, capture_output=True, text=True).stdout)
sys.exit(1 if bad else 0)
