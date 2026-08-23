# -*- coding: utf-8 -*-
# ASR 重审模板：python -X utf8 reaudit_episode.template.py <ProjectRoot> <U01,U02,...>
# 依赖本地 ASR 服务（默认 http://127.0.0.1:4766/asr，POST {audio_path, language}）
import json, io, os, sys, urllib.request
ASR = os.environ.get("ASR_URL", "http://127.0.0.1:4766/asr")
base = os.path.join(sys.argv[1], "03_片段") + "/"
out = os.path.join(sys.argv[1], "05_日志", "asr") + "/"
units = sys.argv[2].split(",")
os.makedirs(out, exist_ok=True)
for u in units:
    vp = base + u + "_v1.mp4"
    payload = json.dumps({"audio_path": vp, "language": "zh"}).encode("utf-8")
    req = urllib.request.Request(ASR, data=payload, headers={"Content-Type": "application/json; charset=utf-8"}, method="POST")
    with urllib.request.urlopen(req, timeout=600) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    with open(out + u + "_v1.json", "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)
    t = (data.get("text") or "").strip()
    print(u + " len=" + str(len(t)) + " :: " + t[:60])
print("ASR_REAUDIT_DONE")
