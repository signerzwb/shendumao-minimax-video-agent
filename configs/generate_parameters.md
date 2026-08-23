# 标准生成参数（定标）

| 项 | 值 | 说明 |
|---|---|---|
| Megapixels | 0.8 | 0.9→0.8 实测快 ~20%，画质可接受（定标） |
| AspectRatio | 16:9 (Widescreen) | 横版短剧；竖版用 9:16 (Portrait Widescreen) |
| DurationSeconds | 10 | 单单元时长 |
| Steps | 8 | 配 8 步 turbo LoRA |
| Sampler / Scheduler | euler / simple | 工作流默认 |
| CachePreset | stable | 加速路径（H3CombinedAcceleration）下的档位 |
| DisableAcceleration | 开 | 关闭组合加速节点，只保留一个 sage 补丁 |
| UseMemEffSagePatch | 开 | MiniMaxH3MemoryEfficientSageAttentionPatch，一个就够 |
| ReferenceAudioMode | timbre | 音色锚模式（锚音频只识别音色，绝不复播） |
| ReferenceImageSize | match | 参考图跟随目标分辨率 |
| MaxRetries | 3 | 方向审计不过自动换 seed 重试 |

## 单条耗时基线（RTX 3090，8 步+sage）
1340–1410 秒/条（约 22–24 分钟）；首条含模型加载更久。

## 已否掉的路（勿回退）
- 4 步 turbo LoRA（无 sage）：快 24%（1030s vs 1363s）但稳定性不及 8 步 → 弃用
- fp8 clip（3090 无 FP8 硬件）：无收益 → 弃用
