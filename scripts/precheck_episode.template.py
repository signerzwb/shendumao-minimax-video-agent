# -*- coding: utf-8 -*-
# 提示词预检模板：python -X utf8 precheck_episode.template.py <ProjectRoot>
# 校验 6 段式结构、summary 前缀、镜头时序、<d> 标注、禁词、参考图/音频数量与单元表一致
# ---- 按本集填写 FILES 与 EXPECTED（picture 数, audio 数）----
FILES = ["U01_例.txt", "U02_例.txt"]
EXPECTED = {"U01": (3, 1), "U02": (4, 2)}
# -----------------------------------------------
import io, os, re, sys
BASE = sys.argv[1]
PROMPTS = os.path.join(BASE, "01_提示词")
REQ = ["subject_definitions", "summary", "retention_analysis", "detailed_description", "overall_soundscape", "non_diegetic_music"]
FORBIDDEN = ["保持完整一致", "保持场景一致"]
bad = 0
for name in FILES:
    tag = name.split("_")[0]
    p = os.path.join(PROMPTS, name)
    text = io.open(p, encoding="utf-8-sig").read()
    issues = []
    heads = [m.group(1) for m in re.finditer(r"(?m)^([a-z_]+):\s*$", text)]
    if heads != REQ:
        issues.append("sections wrong: " + ",".join(heads))
    sm = re.search(r"(?s)summary:\s*\n(.*?)(?=\n[a-z_]+:|\Z)", text)
    if sm and not sm.group(1).strip().startswith("["):
        issues.append("summary must start with [")
    dd_m = re.search(r"(?s)detailed_description:\s*\n(.*?)(?=\n[a-z_]+:|\Z)", text)
    dd = dd_m.group(1) if dd_m else ""
    if "[Shot 1]" not in dd:
        issues.append("detailed_description missing [Shot 1]")
    for m in re.finditer(r"\[Shot ([2-9][0-9]*)\](.*?)(?=\[Shot [0-9]+\]|$)", dd, re.S):
        if not re.match(r"\s*At \d{2}:\d{2}\.\d{3},", m.group(2)):
            issues.append("Shot " + m.group(1) + " must start with 'At MM:SS.mmm,'")
    for m in re.finditer(r"<d>.*?</d>", dd):
        line = [ln for ln in dd.splitlines() if m.group(0) in ln]
        ln = line[0] if line else ""
        if not re.search(r"\(S[1-9][0-9]*\)", ln):
            issues.append("a <d> line lacks (S#): " + ln[:60])
    od = re.search(r"(?s)overall_soundscape:\s*\n(.*?)(?=\n[a-z_]+:|\Z)", text)
    if od and "<d>" in od.group(1):
        issues.append("<d> found inside overall_soundscape")
    for w in FORBIDDEN:
        if w in text:
            issues.append("forbidden word: " + w)
    pics = len(set(re.findall(r"<Picture (\d+)>", text)))
    auds = len(set(re.findall(r"<Audio (\d+)>", text)))
    ep = EXPECTED[tag]
    if pics != ep[0]:
        issues.append("pictures %d != expected %d" % (pics, ep[0]))
    if auds != ep[1]:
        issues.append("audios %d != expected %d" % (auds, ep[1]))
    if issues:
        bad += 1
        print("FAIL " + name)
        for i in issues:
            print("   - " + i)
    else:
        print("OK   " + name + "  (pics=%d auds=%d, %d chars)" % (pics, auds, len(text)))
print()
print("PRECHECK:", "ALL PASS" if bad == 0 else str(bad) + " FILE(S) FAILED")
sys.exit(0 if bad == 0 else 1)
