# -*- coding: utf-8 -*-
"""Fast orientation audit for H3 videos (orientation-adaptive; landscape-first).

Usage:
    set VIDEO_PATH=<video path>
    optional USE_VISION=1 for vLLM confirmation on inconclusive frames
    python audit_h3_orientation.py
"""

import os, base64
import io
import json
import math
import os
import subprocess
import sys
import shutil
import tempfile
import urllib.request

import cv2
import numpy as np
from PIL import Image


FFMPEG = os.environ.get("FFMPEG_EXE") or os.path.join(os.environ.get("COMFYUI_ROOT", "SET_YOUR_COMFYUI_ROOT"), "models", "upscale_video", "Topaz Video AI", "ffmpeg.exe")
VLLM_URL = os.environ.get("VLLM_URL", "http://127.0.0.1:8778/v1/chat/completions")
VLLM_MODEL = "Qwen3.8-27B"


def load_gray(path):
    data = np.fromfile(path, dtype=np.uint8)
    img = cv2.imdecode(data, cv2.IMREAD_GRAYSCALE)
    return img


def edge_verdict(img):
    h, w = img.shape
    edges = cv2.Canny(img, 50, 150)
    lines = cv2.HoughLinesP(
        edges,
        1,
        np.pi / 180,
        threshold=60,
        minLineLength=max(24, min(h, w) // 12),
        maxLineGap=8,
    )
    near_h = 0
    near_v = 0
    diag = 0
    if lines is not None:
        for x1, y1, x2, y2 in lines[:, 0]:
            if x2 == x1:
                ang = 90.0
            else:
                ang = abs(math.degrees(math.atan2(y2 - y1, x2 - x1)))
            if ang > 90:
                ang = 180 - ang
            if ang <= 12:
                near_h += 1
            elif ang >= 78:
                near_v += 1
            else:
                diag += 1
    total = near_h + near_v + diag
    if total < 20:
        return "INCONCLUSIVE", {"h": near_h, "v": near_v, "d": diag}
    h_share = near_h / (near_h + near_v) if (near_h + near_v) else 0
    if h_share < 0.12 and near_v > 0.25 * total:
        return "ROTATED", {"h": near_h, "v": near_v, "d": diag}
    return "OK", {"h": near_h, "v": near_v, "d": diag}


def face_verdict(img):
    cascade = cv2.CascadeClassifier(cv2.data.haarcascades + "haarcascade_frontalface_default.xml")
    variants = {
        "orig": img,
        "rot90": cv2.rotate(img, cv2.ROTATE_90_CLOCKWISE),
        "rot270": cv2.rotate(img, cv2.ROTATE_90_COUNTERCLOCKWISE),
    }
    counts = {}
    for label, im in variants.items():
        gray = cv2.equalizeHist(im)
        faces = cascade.detectMultiScale(gray, scaleFactor=1.1, minNeighbors=5, minSize=(40, 40))
        counts[label] = len(faces)
    if counts["orig"] > 0 and counts["rot90"] == 0 and counts["rot270"] == 0:
        return "OK", counts
    if counts["orig"] == 0 and (counts["rot90"] + counts["rot270"]) > 0:
        return "ROTATED", counts
    return "INCONCLUSIVE", counts


def extract_frames(video_path, sample_count=3):
    tmp = tempfile.mkdtemp(prefix="h3_orient_")
    probe = subprocess.run(
        [
            os.path.join(os.environ.get("COMFYUI_ROOT", "SET_YOUR_COMFYUI_ROOT"), "models", "upscale_video", "Topaz Video AI", "ffprobe.exe"),
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=noprint_wrappers=1:nokey=1",
            video_path,
        ],
        capture_output=True,
        text=True,
    )
    try:
        duration = float(probe.stdout.strip())
    except ValueError:
        duration = 8.0
    times = [duration * (i + 1) / (sample_count + 1) for i in range(sample_count)]
    paths = []
    for idx, t in enumerate(times):
        out = os.path.join(tmp, f"frame_{idx}.png")
        subprocess.run(
            [
                FFMPEG,
                "-y",
                "-hide_banner",
                "-loglevel",
                "error",
                "-ss",
                f"{t:.2f}",
                "-i",
                video_path,
                "-frames:v",
                "1",
                "-q:v",
                "2",
                out,
            ],
            check=True,
        )
        paths.append(out)
    return tmp, paths


def vision_verdict(path):
    img = Image.open(path).convert("RGB")
    if max(img.size) > 768:
        img.thumbnail((768, 768))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    b64 = base64.b64encode(buf.getvalue()).decode("ascii")
    orient = "horizontal" if img.size[0] >= img.size[1] else "vertical"
    orient_question = (
        "Is the content of this " + orient + " frame rotated 90 degrees, "
        "meaning the actual scene content has the wrong orientation for this frame shape?"
    )
    payload = {
        "model": VLLM_MODEL,
        "messages": [
            {
                "role": "system",
                "content": (
                    "You are a deterministic orientation classifier. "
                    "Always end with exactly one JSON object: "
                    '{"rotated90": true or false, "reason": "short"}'
                ),
            },
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": orient_question},
                    {
                        "type": "image_url",
                        "image_url": {"url": "data:image/png;base64," + b64},
                    },
                ],
            },
        ],
        "max_tokens": 600,
        "temperature": 0,
    }
    req = urllib.request.Request(
        VLLM_URL,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=300) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    msg = data.get("choices", [{}])[0].get("message", {})
    text = (msg.get("content") or msg.get("reasoning") or "").lower()
    if '"rotated90": true' in text or '"rotated90":true' in text:
        return "ROTATED"
    if '"rotated90": false' in text or '"rotated90":false' in text:
        return "OK"
    return "INCONCLUSIVE"


def main():
    video = os.environ.get("VIDEO_PATH", "")
    if not video or not os.path.exists(video):
        print("ERROR missing VIDEO_PATH")
        return 2
    use_vision = os.environ.get("USE_VISION", "1") == "1"
    use_face = os.environ.get("USE_FACE", "0") == "1"
    tmp_dir, frames = extract_frames(video)
    verdicts = []
    try:
        for f in frames:
            img = load_gray(f)
            if img is None:
                verdicts.append("INCONCLUSIVE")
                continue
            edge_v, stats = edge_verdict(img)
            face_v, face_stats = (None, {})
            if use_face:
                face_v, face_stats = face_verdict(img)
            if edge_v == "ROTATED" or face_v == "ROTATED":
                verdict = "ROTATED"
            elif edge_v == "OK" or face_v == "OK":
                verdict = "OK"
            else:
                verdict = "INCONCLUSIVE"
            print(
                f"frame {os.path.basename(f)}: {verdict} edge={stats}"
                + (f" face={face_stats}" if use_face else ""),
                flush=True,
            )
            if use_vision and verdict in ("INCONCLUSIVE", "ROTATED"):
                vv = vision_verdict(f)
                print(f"frame {os.path.basename(f)} vision: {vv}", flush=True)
                if verdict == "INCONCLUSIVE":
                    verdict = vv
                elif vv == "OK":
                    verdict = "OK"
            verdicts.append(verdict)
        if "ROTATED" in verdicts:
            print("VERDICT=ROTATED")
            return 1
        if "INCONCLUSIVE" in verdicts and "OK" not in verdicts:
            print("VERDICT=INCONCLUSIVE")
            return 3
        print("VERDICT=OK")
        return 0
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
