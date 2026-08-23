# 神都猫minimax 自动化短片制作agent v1.0

> MiniMax H3 参考图生视频 · 多角色对话动画短片生产线
> 一套 Codex skill + 本地 ComfyUI 参考配置，把"剧本 → 分镜 → 参考图 → 提示词 → 批量生成 → 质检 → 粗剪"整条流水线固化成可复用的 agent 工作流。

## 这套东西是什么
- **4 个 Codex skill**（见 `skills/`）：总纲 `h3-pipeline`、提示词规范 `h3-prompt-spec`、生成环境 `h3-comfyui-generate`、质检交付 `h3-qc`
- **一套脚本**（见 `scripts/`）：H3 生成器/审计包装器（脱敏后）、批次/预检/拼剪/ASR 重审/音色切取/本地 Krea2 出图模板、发布前密钥扫描器
- **一组参考配置**（见 `configs/`）：ComfyUI 启动参数、标准生成参数表、模型清单、本地服务接口、Krea2 T2I 工作流

已验证战绩：边牧动画系列 7+ 集、180+ 个 10 秒单元的稳定量产（单卡 RTX 3090）。

## 前置要求（自备，本仓库不含）
| 项 | 说明 |
|---|---|
| GPU | 单张 24GB+（RTX 3090 为基准机） |
| ComfyUI | 0.31.x + MiniMax H3 系列自定义节点（MiniMaxH3* / PathchSageAttentionKJ / H3CombinedAcceleration 等，自装） |
| 模型权重 | 见 `configs/models.md` 文件清单 —— **MiniMax H3 为闭源权重，仓库只列文件名，不托管** |
| 本地服务 | ASR 服务 :4766（whisper 系，部署自定）；vLLM :8778 可选（视觉审计） |
| 图像生成 | 本地 Krea2 T2I 工作流（已附参考 JSON），或任意 OpenAI 兼容图像 API（key 自持） |

## 快速开始
1. 按 `configs/env.template` 填环境变量（COMFYUI_ROOT、FFMPEG_EXE、各本地服务地址等）
2. 启动 ComfyUI（参数见 `configs/comfyui_launch_args.txt`），确认 /system_stats 与 /queue 正常
3. 安装 skill：把 `skills/` 整体拷进 `$CODEX_HOME/skills/`（或按 manifest 装成 plugin）
4. 在 Codex 里直接说："按 h3-pipeline 给我做一集《XXX》，12 个 10 秒单元" —— agent 会按总纲走完全流程（分镜先给你过目再开跑）

## 目录结构
```
├── .codex-plugin/plugin.json      # plugin manifest
├── skills/
│   ├── h3-pipeline/               # 生产线总纲（目录约定/音色锚生命周期/全流程/纪律）
│   ├── h3-prompt-spec/            # 六段式提示词规范 + 示例
│   ├── h3-comfyui-generate/       # 节点图/参数/运维/本地出图
│   └── h3-qc/                     # 三层 QC/翻车对策/报告模板/粗剪
├── scripts/                       # 脱敏后的引擎脚本 + 各阶段模板
└── configs/                       # 参考配置（启动参数/参数表/模型清单/服务/工作流）
```

## 脱敏声明
本仓库**不包含**：任何 API key、任何私有中转地址、任何模型权重、任何生成成片。
- 所有服务地址均为 127.0.0.1 本地回环
- 所有路径均为占位符（SET_YOUR_COMFYUI_ROOT 等），实际路径由环境变量注入
- 模型只列文件名清单（configs/models.md）
- 发布前跑 `python scripts/publish_scan.py` 自动扫密钥/绝对路径/可疑字符串，有命中即拒绝

## 许可
MIT（见 LICENSE）。MiniMax H3 模型权重及其衍生 LoRA 的权利归原版权方，使用者须自行合规获取。
