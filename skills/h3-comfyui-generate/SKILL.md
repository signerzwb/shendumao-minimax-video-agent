---
name: "h3-comfyui-generate"
description: "本地 ComfyUI 跑 MiniMax H3 参考图生视频：启动参数、节点图接线、标准生成参数、音色/参考图传参、API 提交流程、本地 Krea2 出图、VRAM 与批次运维。配置或排障 H3 生成环境时使用。"
---

# H3 本地生成环境（ComfyUI）

## 服务与启动
- ComfyUI 0.31.x，API 端口 8111（单卡专用；8112 等副实例已废弃）
- 启动参数（参考 configs/comfyui_launch_args.txt）：
  `python main.py --listen 0.0.0.0 --port 8111 --cuda-device 0 --enable-dynamic-vram --disable-xformers --database-url sqlite:///<每端口独立db>`
- 进程结构：venv python 是引导壳，会 re-exec 给系统 Python（两个 main.py 进程属正常，勿误杀）
- 依赖服务（全部 localhost，见 configs/services.md）：ASR :4766（必需）、vLLM :8778（视觉方向审计，可选）

## 节点图接线（scripts/h3_local_generate.ps1 自动搭建）
| 节点 | class_type | 作用 |
|---|---|---|
| 127 | UNETLoader | H3 unet（int8 剪枝版） |
| 128 | CLIPLoader | qwen3vl-32b（bf16/int8/fp8 三选一） |
| 129 | 种子节点 | noise_seed = Seed |
| 132 | 时长节点 | value = DurationSeconds |
| 115 | 分辨率节点 | aspect_ratio + megapixels |
| 136 | 参考图尺寸 | match（跟随参考图） |
| 138 | 提示词节点 | 六段式全文 |
| 124 | KSampler | steps/scheduler/model |
| 126/130 | VAE/音频链 | 参考图与参考音频进图 |
| 148 | LoraLoaderModelOnly | 8 步 turbo LoRA（有 LoRA 时 model 源切到 148） |
| 149 | MiniMaxH3MemoryEfficientSageAttentionPatch | **sage 内存优化补丁，标准配置必开** |
| 143 | H3CombinedAcceleration | 仅"加速路径"（不常用）；DisableAcceleration 时移除 |
| 92 | SaveImage | filename_prefix = 单元名 |
两条路径：`DisableAcceleration` 时模型 127/148 → 149(sage) → 124/126；否则走 143 组合加速节点。我们的标准 = DisableAcceleration + UseMemEffSagePatch（只挂 149 一个 sage 节点）。

## 标准参数（定标，勿随手改）
| 项 | 值 | 备注 |
|---|---|---|
| Megapixels | 0.8 | 0.9→0.8 实测快 20%，画质可接受（用户定标） |
| AspectRatio | 16:9 (Widescreen) | 横版短剧 |
| DurationSeconds | 10 | |
| Steps | 8 | 配 8 步 turbo LoRA |
| CachePreset | stable | |
| Clip | qwen3vl_32b bf16 | 3090 上 fp8 clip 无收益（无 FP8 硬件） |
| UNET | minimax_h3_ref2va_pruned_int8_convrot | |
| LoRA | minimax_h3_fl2v_turbo_8step | |
单条耗时基线：约 1340–1410 秒（约 22–24 分钟），首条含模型加载更久。

## 已做过的对比实验（别再重复踩）
- **4 步 turbo LoRA（无 sage）**：1030s vs 1363s（快 24%），但用户目检判定整体不如 8 步稳定 → **弃用**
- **fp8 clip（3090）**：无收益 → 弃用
- 换 LoRA/步数会改变采样轨迹：**同 seed 换配置 ≠ 同画面**，A/B 对比时要有这个预期

## VRAM 运维
- --enable-dynamic-vram 会自动把不用的模型换出到系统内存（本机 188GB 内存，可放心换）
- 图像工作流（Krea2）与视频批次共用一张卡 = 共用一个 ComfyUI 实例；出图完跑视频前无需重启，首个视频单元会慢几分钟（换模型）
- 开批次前确认 /queue 为 0/0

## 提交流程（脚本已封装，手工排障时）
1. POST /prompt（payload: {prompt: 节点图, client_id}）→ 得 prompt_id
2. 轮询 /history?max_items=N 直到 status_str = success/error
3. 成功 → outputs['92'].images 取文件名，路径 = ComfyUI/output/<subfolder>/<file>
4. 失败 → /interrupt 清队列后查 run.json 的 comfy_messages

## 本地 Krea2 出图（参考图生产）
- 工作流：configs/image_workflows/krea2_turbo_t2i.json（提示词=63 节点，分辨率=49 节点，LoRA/扩写开关=67/68）
- 驱动：scripts/krea_image_gen.py（已旁路 LLM 扩写分支；3:2 1.57MP ≈ 1536x1024）
- 参考图提示词模板：角色="Character reference sheet, ... full body standing pose, pure white seamless studio background... Clean 2D cel animation style, clear dark outlines, large simple shapes, no shadow, no floor line, no photoreal, no 3D, no text, no watermark"；场景=同上句式 + "no characters, no people, no animals"
- 出完必须逐张目检（文字水印、风格漂移、角色特征缺失）再入库
- 若有 OpenAI 兼容图像中继，可用 gpt-image-2（key 放环境变量，仓库不含任何 key）

## 模型清单（自备，仓库不托管）
见 configs/models.md —— MiniMax H3 系列权重闭源，只能列文件名。
