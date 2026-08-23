# 模型清单（全部自备，本仓库不托管权重）

> MiniMax H3 系列为闭源权重。以下只列**文件名**（放 ComfyUI 的 models 目录），获取途径与授权自行解决。

## 视频侧（H3 主链路）
| 文件 | 位置 | 用途 |
|---|---|---|
| minimax_h3_ref2va_pruned_int8_convrot.safetensors | models/unet/ | 主 UNET（int8 剪枝，24GB 卡主力） |
| qwen3vl_32b_minimax_h3_bf16.safetensors | models/text_encoders/ | 主文本编码器（bf16；靠 dynamic-vram 换出） |
| qwen3vl_32b_minimax_h3_int8_convrot.safetensors | models/text_encoders/ | 同上 int8 变体（显存更省） |
| qwen3-vl-32b-minimax-h3-fp8-comfyui.safetensors | models/text_encoders/ | 同上 fp8 变体（3090 无收益，新卡参考） |
| <H3 VAE 文件，见生成脚本 VAE 节点默认值> | models/vae/ | 视频 VAE |
| video/minimax_h3_fl2v_turbo_8step_v1.0_comfyui_bf16.safetensors | models/loras/ | 8 步 turbo LoRA（标准） |
| video/minimax_h3_fl2v_turbo_4step_v0.1_768p_sla_comfyui_bf16.safetensors | models/loras/ | 4 步 LoRA（实验用，已弃用） |
| MiniMax-H3-Ref2VA-Q4_K_M.gguf / qwen3vl_32b_minimax_h3-Q4_K_M.gguf | models/unet、text_encoders | GGUF 低显存方案（可选） |

## 图像侧（参考图生产，本地 Krea2 T2I）
| 文件 | 位置 |
|---|---|
| krea2_turbo_fp8_scaled.safetensors | models/unet/ |
| qwen3vl_4b_bf16.safetensors | models/text_encoders/（CLIPLoader type=krea2 可解析） |
| qwen/qwen_image_vae.safetensors | models/vae/ |
| krea2_darkbrush.safetensors | models/loras/（可选风格 LoRA，默认关） |

## 自定义节点（ComfyUI 自装）
MiniMaxH3* 系列（Loaders / MotionContext / Trim / SaveLatent / MemoryEfficientSageAttentionPatch 等）、PathchSageAttentionKJ、H3CombinedAcceleration、ComfySwitchNode、PreviewAny、ResolutionSelector、TextGenerate（可选）
