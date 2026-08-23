# -*- coding: utf-8 -*-
# 音色锚切取：python -X utf8 extract_voice_refs.py <源视频.mp4> <起始秒> <结束秒> <输出.wav>
# 用法：角色首次发声的单元出片后，切出其台词所在镜头时间窗，存为 02_音色参考\Xxx_ref_v1.wav
import os, subprocess, sys
FFMPEG = os.environ.get("FFMPEG_EXE") or os.path.join(os.environ.get("COMFYUI_ROOT", "SET_YOUR_COMFYUI_ROOT"), "models", "upscale_video", "Topaz Video AI", "ffmpeg.exe")
src, start, end, out = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
os.makedirs(os.path.dirname(out), exist_ok=True)
r = subprocess.run([FFMPEG, "-y", "-ss", str(start), "-to", str(end), "-i", src,
                    "-vn", "-ac", "1", "-ar", "24000", "-acodec", "pcm_s16le", out],
                   capture_output=True, text=True)
if r.returncode != 0 or not os.path.exists(out) or os.path.getsize(out) < 8000:
    print("EXTRACT_FAIL " + out + " :: " + r.stderr[-400:])
    sys.exit(1)
print("EXTRACT_OK " + out + " (" + str(os.path.getsize(out)) + " bytes)")
