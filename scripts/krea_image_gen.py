# -*- coding: utf-8 -*-
# 本地 ComfyUI Krea2 T2I 出图驱动（角色参考图/场景图，llms 中继不可用时的本地替代）
# 用法：python -X utf8 krea_image_gen.py <工作流JSON> <项目根>
# 工作流：configs/image_workflows/krea2_turbo_t2i.json（提示词=63 节点，分辨率=49 节点）
# 注意：已自动摘掉 LLM 扩写分支（Refine=False 时本就旁路），避免白白消耗时间
import json, io, os, time, copy, shutil, urllib.request
WF, BASE = None, None
if len(sys.argv) >= 3:
    WF, BASE = sys.argv[1], sys.argv[2]
import sys
API = os.environ.get("COMFYUI_API", "http://127.0.0.1:8111")
OUTROOT = os.path.join(os.environ.get("COMFYUI_ROOT", "SET_YOUR_COMFYUI_ROOT"), "output")

# ---- 本集要出的图（tag, 项目内相对路径, 提示词）----
JOBS = [
    ("char_main", "03_角色资产/01_主角_v1_1024.png",
     "Character reference sheet, a young Chinese scholar boy of sixteen ... full body standing pose, pure white seamless studio background, soft even lighting. Clean 2D cel animation style, clear dark outlines, large simple shapes, no shadow on the background, no floor line, no photoreal, no 3D, no text, no watermark."),
    ("scene1", "04_场景道具/01_场景A_v1_1024.png",
     "Scene reference background, ... Clean 2D cel animation background style, clear dark outlines, large simple shapes, no characters, no people, no animals, no text, no watermark."),
]

TEMPLATE = json.load(io.open(WF, encoding="utf-8-sig"))

def build_graph(tag, prompt, idx):
    g = copy.deepcopy(TEMPLATE)
    g["65"]["inputs"]["on_true"] = ["63", 0]   # 旁路 LLM 扩写
    for dead in ("60", "61", "62"):
        g.pop(dead, None)
    g["63"]["inputs"]["value"] = prompt
    g["49"]["inputs"]["aspect_ratio"] = "3:2 (Photo)"
    g["49"]["inputs"]["megapixels"] = 1.57
    g["49"]["inputs"]["multiple"] = 8
    g["67"]["inputs"]["value"] = False
    g["68"]["inputs"]["value"] = False
    g["29"]["inputs"]["filename_prefix"] = "agentasset_" + tag
    g["53"]["inputs"]["seed"] = 880000 + idx
    return g

def submit(graph, client_id):
    payload = json.dumps({"prompt": graph, "client_id": client_id}).encode("utf-8")
    req = urllib.request.Request(API + "/prompt", data=payload, headers={"Content-Type": "application/json; charset=utf-8"})
    r = urllib.request.urlopen(req, timeout=60)
    return json.load(r)["prompt_id"]

def wait_done(prompt_id, timeout=1500):
    t0 = time.time()
    while time.time() - t0 < timeout:
        h = json.load(urllib.request.urlopen(API + "/history?max_items=50", timeout=30))
        entry = h.get(prompt_id)
        if entry is not None and entry.get("status", {}).get("status_str") in ("success", "error"):
            return entry
        time.sleep(5)
    return None

def main():
    for idx, (tag, rel, prompt) in enumerate(JOBS):
        out = os.path.join(BASE, rel)
        if os.path.exists(out) and os.path.getsize(out) > 1024:
            print("SKIP " + tag + " (exists)", flush=True)
            continue
        t0 = time.time()
        print("GEN " + tag + " ...", flush=True)
        try:
            pid = submit(build_graph(tag, prompt, idx + 1), "agent-krea")
            entry = wait_done(pid)
            if entry is None or entry["status"]["status_str"] != "success":
                print("FAIL " + tag, flush=True)
                continue
            item = entry["outputs"]["29"]["images"][0]
            src = os.path.join(OUTROOT, item.get("subfolder", ""), item["filename"])
            os.makedirs(os.path.dirname(out), exist_ok=True)
            shutil.copy2(src, out)
            print("OK " + tag + " -> " + out + " (" + str(os.path.getsize(out)) + " bytes)", flush=True)
        except Exception as e:
            print("FAIL " + tag + ": " + repr(e), flush=True)
    print("KREA_ASSETS_DONE")

if __name__ == "__main__":
    main()
