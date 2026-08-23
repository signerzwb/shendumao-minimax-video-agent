---
name: "h3-prompt-spec"
description: "MiniMax H3 Ref2VA 六段式提示词写法规范：section 结构、镜头时序、台词标注、音色锚绑定、场景描述公式、一致性铁律与预检清单。写或改 H3 视频提示词时使用。"
---

# H3 Ref2VA 提示词规范

## 六个 section，固定顺序、每行小写+冒号开头
```
subject_definitions:
summary:
retention_analysis:
detailed_description:
overall_soundscape:
non_diegetic_music:
```
- 全文只能出现这 6 个行首小写标题，顺序不可乱；其他行不得以"小写词+冒号"开头
- 每个 <Picture N> 在 subject_definitions 里必须有对应 <Subject N> 描述（N 与 ReferenceImages 数组顺序一一对应）
- 每个 <Audio N> 在 subject_definitions 声明、在 retention_analysis 绑定到唯一一句台词

## summary
以方括号任务类型开头：`[reference generation]` 或（有任何音色参考时）`[reference generation + audio reference]`，后接一句英文剧情概述（10-second horizontal 16:9 2D animated shot...）。

## 镜头时序（detailed_description）
- 第一段固定写全局风格块（赛璐璐风格、角色体态规则、画幅声明"never rotated 90 degrees"）
- [Shot 1] 后写 `0.0-<end>:` 区间 + 场景布局；[Shot 2]+ 必须写成 `At MM:SS.mmm,` 开头
- 台词数→镜头数：1 句=2 镜头(0.0–5.0/@5.0)；2 句=3 镜头(0.0–3.5/@3.5/@7.0)；3 句=4 镜头(0.0–3.0/@3.0/@5.5/@7.5)
- 每句台词所在镜头内写：`Xxx (S#) ... says in ...: <d>[Chinese] 台词</d>`，且该行必须含 (S#)

## 三种声音写法
1. **首次发声（无参考）**：不加 <Audio>；台词行写完整声音描述："says in a soft, slightly breathy, polite young male voice of a sixteen-year-old student, gentle as if reading aloud: <d>...</d>"；retention_analysis 里声明该角色 no reference audio + 必须按描述新合成
2. **音色锚（已入库）**：subject_definitions 加 `<Audio N> is Xxx (S#); this reference audio is only a timbre anchor for Xxx's voice - it identifies the speaker and is never replayed.`；retention_analysis 加绑定行："timbre_reference bound to one line only - Line A in [Shot 2]; freshly synthesize Line A in this same voice...; do not copy or reuse the reference audio directly."；台词行写 "in his anchored ... voice matching <Audio N> exactly"
3. **Speaker hard rule**（retention_analysis 末尾）：逐句写死"Line A is spoken by Xxx only, in his anchored ... voice; no other character may speak in this clip; no line is ever repeated; no extra voices."

## 场景描述公式（每个 [Shot] 都要写全）
角色（谁、站位、朝向）+ 场景布局（陈设、方位、层次）+ 动作（具体动词、幅度、节奏点）+ 运镜（景别+推拉摇移+速度）+ 节奏（一个词定性）+ 光影（色温、主光源、氛围光）+ 电影感（景深、前景虚化、质感比喻）
再加两句保险："all standing characters stand firmly on the ground, nobody floats, tilts sideways, or lies across the frame" 与 "Only the listed characters appear in this clip; no additional dogs, people, or animals appear."

## 一致性铁律（被验证过的防翻车条款）
- 服装归属写进全局块："Zhu Zhu always keeps his small crooked red cap; Bai Bai always keeps his small blue vest"（每个常服角色一条）
- 某角色本单元不出现 → 明写缺席："Xxx does not appear in this clip - no ... appears anywhere in the frame."（防"帽子跑到别人头上"、"演员表外的狗"）
- 道具上禁文字："no text, letters, or symbols on any sign, barrel or prop"（防乱码字）
- 禁词（precheck 会拦）：保持完整一致 / 保持场景一致

## overall_soundscape
列 5–8 个与画面声源同步的音效（含台词之外的呼吸/脚步/环境）；必须含 "No voices other than the N lines."；禁止出现 <d>。

## non_diegetic_music
每单元必须有具体描述（乐器+情绪+与台词的关系："stays low under the dialogue"）；不许写 None（用户要求人声/音效/音乐三全）。

## 预检清单（跑 precheck 脚本自动查）
6 段顺序 ✓ summary 方括号 ✓ [Shot 1] 存在 ✓ Shot2+ "At MM:SS.mmm," ✓ 每个 <d> 行有 (S#) ✓ soundscape 无 <d> ✓ 无禁词 ✓ <Picture>/<Audio> 计数与单元表一致

## 完整示例
见 references/examples/example_prompt_2line.txt（2 句台词 3 镜头标准结构，含音色锚 + 缺席声明 + 全部硬规则）。
