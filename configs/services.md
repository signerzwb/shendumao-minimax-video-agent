# 本地服务接口（全部 127.0.0.1，部署方式自定）

## ASR（必需）— 默认 http://127.0.0.1:4766/asr
- POST /asr，body: {"audio_path": "本地mp4/音频路径", "language": "zh"}
- 返回: {"text": "识别文本", ...}
- 用于：粗剪前逐单元台词重审、重做后复核
- 注意：客户端必须按 UTF-8 发 body（PowerShell Invoke-RestMethod 直发中文会坏，用 Python urllib）
- 已知特性：whisper 系对纯静音段会产出 CTA 幻觉字幕与同音字误差 → QC 时归类“听检项”，不算模型错

## vLLM（可选）— 默认 http://127.0.0.1:8778/v1/chat/completions
- 方向审计用的视觉/语言模型（判断成片是否横屏、角色朝向是否反）
- 不提供时：审计降级为人工检查（transcript 标 manual review required）

## ComfyUI — 默认 http://127.0.0.1:8111
- 标准 REST：/prompt（提交）、/history（轮询）、/queue（状态）、/system_stats（VRAM）
- 启动参数见 comfyui_launch_args.txt
