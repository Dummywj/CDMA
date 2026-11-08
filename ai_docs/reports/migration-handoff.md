# CDMA 远端工作交接

更新日期：2026-11-03。

## 当前工作位置与用户意图

- 用户明确要求：提交并推送当前项目到 GitHub，在 `ssh cherry-lite-ts` 的 `~/projects` 下克隆，迁移当前 Codex 对话，后续直接在该主机上工作。
- 远端工作目录：`/home/yuweijie/projects/cdma`。后续项目的读取、修改、MATLAB 运行和 Git 操作均以此目录为准。
- SSH：`cherry-lite-ts`，用户 `yuweijie`。本地原目录 `/Users/cherrywj/Desktop/30-labshit/cdma` 保留为迁移来源，不再作为后续实施主目录。
- GitHub：`https://github.com/Dummywj/CDMA`，分支 `main`。
- 本次已提交并推送：`2a192df refactor: simplify project organization and document pulse shaping`。此前 Searcher 修正提交 `03b9a47` 一并推送。
- 当前 Codex 会话：`01a07552-77e9-7522-8c44-32acbe3a6d82`。完整 JSONL 备份和机器迁移清单位于本目录。迁移仅更新工作目录元数据，保留历史消息内容。
- 用户最新 AGENTS.md 已明确取代旧版；已删除旧 roles 配置，不再按 teacher/researcher/executor 强制分工。未经用户或有效规则要求，不创建子 Agent。

## 项目规则

- 项目为 CDMA 无线数据传输训练，最终包括浮点、定点、RTL 与硬件交叉验证。
- 文档中文，代码注释与 Git 提交信息英文；用户习惯 `feat:`、`fix:`、`docs:`、`refactor:` 提交格式。
- 新建 docs 文档同步更新 `docs/README.md` 索引。设计歧义先查 `docs/decisions/`。
- material 每份材料独立目录，读取 Markdown；文档转 Markdown 使用用户指定的 markitdown 工具。旧工具路径在 Mac，远端使用前需重新确认。
- 周报参考 `submit/周报要求.docx`，正文 Fangsong_GB、12 pt。
- 用户偏好所有 Simulink 模块平铺于顶层，避免过多层级。解释以代码实际实现为依据，逐步讲清通信原理。

## 已确定的参数和边界

- 链路参照 cdma2000 SR1/RC1 的 IS-95 兼容前向链路，是教学简化版，并非完整标准互通实现。
- `docs/decisions/01-frame-length.md`：业务帧 20 ms，同步帧 26 2/3 ms，导频连续；80 ms 是四个业务帧、三个同步帧的共同批次。
- `docs/decisions/02-baseline-payload.md`：每业务帧 192 个全业务位，不加 CRC、不加尾零；逐帧零状态卷积编码，截断软输入 Viterbi。禁止自行恢复 172+12+8 旧方案。
- chip 速率 1.2288 Mchip/s；当前 1 样本/chip；80 ms 为 98304 chip、768 业务位。
- 卷积码 K=9、R=1/2、`poly2trellis(9,[753 561])`，`vitdec(...,40,'trunc','unquant')`。
- Walsh 长度 64：导频 W0，同步 W32，业务 W1；Sylvester Hadamard 行序、零起始编号。
- 幅度：业务 1、导频 0.5、同步 0.25。同步源为固定 96 位物理测试模式，不是完整同步消息。
- 复短 PN 为 `(pI+j*pQ)/sqrt(2)`，32768 chip 一周期；IQSpread 对每个实码片同时施加 I/Q PN，不是把相邻两码片分别送 I/Q。
- 横轴为业务位 Eb/N0，不是采样 SNR。当前复 AWGN 总方差为 `128/10^(EbNoDb/10)`。

## 已完成的浮点阶段

### 单径基线

- `matlab/baseline/` 保存 `.m` 与 `baseline.slx`。
- 单径 AWGN、理想同步；没有 Searcher/Rake，后端 PN/Walsh 解扩、逆交织、非量化 Viterbi。
- 41 点 `-4:0.25:6`，每点 1000 批、768000 位。BER=1e-3 所需 Eb/N0 约 3.109 dB。
- 基线噪声种子仍在不同 Eb/N0 点复用同一组基础噪声，尚未更改。

### 固定两径同步与 Rake

- `matlab/syncrake/` 保存 `.m` 与 `syncrake.slx`，发端沿用基线。
- 信道为固定两径叠加 AWGN：延迟 `[2;7]` chip，增益 `[1;0.6*exp(1j*0.35)]`。这不是瑞利衰落。
- 每批独立线性延迟、零填边界并保留尾样本；不是跨批持续流式信道。
- MatchFilter 目前直通：`samplesPerChip=1`，`matchFilterTaps=1`，群时延 0。
- Searcher 以已知同步测试波形在 0..12 chip 候选中相关，尚非完整的 PN 初捕获、同步消息解码与系统时间建立。
- PilotEstimate：`hhat=sum(segment.*conj(ref))/sum(abs(ref).^2)`，`ref=0.5*pn`，整批平均；存在有限相关泄漏。
- 每个 Finger 按本路径延迟取数据，PN 共轭解扩后保留复数，Walsh 解扩得到复软值。
- MRC 为 `real(sum(conj(hhat_l)*z_l)/sum(abs(hhat_l).^2))`；最后才取实部，之后解交织和软输入 Viterbi。

### Searcher 修正与新结果

- `03b9a47` 将相关长度从 8192 改为整批 98304 chip。
- 使用峰值/噪声底 >=4 判断第一径锁定；第二峰不可靠时复用第一径，等效单 Finger。
- `modelVersion=2`；`syncMeta` 第 4、5 项现为峰值/噪声底比，不再是原始峰值。
- run_syncrake 为每个 Eb/N0 点加入独立噪声种子偏移 `k*100000`。
- 新增 `compare_ber_theory.m` 和 `diagnose_syncrake.m`。结果文档为 `syncrake-results.md`、`syncrake-fix.md`。
- 修正后 41 点，每点 1000 批、768000 位。BER=1e-3 需约 2.138 dB；1e-4 需约 3.606 dB。
- 2 dB：1039/768000，BER≈0.00135286；6 dB：2/768000，BER≈2.604e-6，样本不足以精确估计很低 BER。
- -4 dB 锁定率82.9%，0.25 dB及以上为100%。锁定判据通过不等于两个延迟都正确，必须分别统计。
- 诊断对照含实际搜索、真实延迟+估计H、真实延迟+真实H、仅第一Finger；完整等增益/MRC四曲线验收仍未完成。

## Claude 会话补充结论

此前已读取 Claude 会话 `1845120f-d6a5-4e69-aad9-813c8c0e810b`（项目分析与整体管理，2026-10-18～22）。

- 曾以理想 BPSK+卷积码临时实验对照无尾零/加尾零/长帧，支持帧尾截断是理论差距的重要原因。
- 该实验记录：2/3/4 dB 无尾零 BER 约 .00792/.00117/.000329；加8尾零约 .00579/.000286/.00000625；最后16位占无尾零错误46%/83%/94%。
- 临时脚本已删除，数值未归档至项目；现有修正文档仍写“尚未验证”。不得把理论曲线当成完全匹配当前短帧方案的严格界限。
- 参考理论卷积码曲线只取前8项距离谱，是近似参照；1.34dB理想两径增益也带有收集额外路径能量、理想合并等假设。

## 当前学习进度：过采样和滤波器

- 已新增并提交 `docs/pic/cdma-link-filter.svg`，仅为下一阶段方案图；代码尚未实现四倍过采样或48抽头成形。
- 用户刚要求从时域与频域解释新增五环节，已完成：①插零上采样；②发端成形 FIR；③接收匹配 FIR；④群时延补偿；⑤选相位与四倍抽取。
- 会话内交互示例保存在 `results/explanations/chip-filter-stages.html`，以规范48系数、单位能量归一化演示实数码片，无噪声单径，不能当作完整链路仿真结果。
- 计划选4样本/chip，Fs=4.9152MHz，Ts≈0.20345us；48抽头每滤波器群时延23.5样本，收发合计47样本=11.75chip。
- 规范系数位于 `material/c-p0002-pn-4694/converted.md` 3.1.3.1.14.1.1表，以及手册README第54、55页。
- 通带至590kHz，740kHz起阻带至少衰减40dB；740kHz不是绝对零频谱边界。
- 匹配滤波应为发射脉冲共轭时间反转；只有此处实数对称系数才可直接同系数。
- 必须修正图的两处过度简化：IS-95 FIR级联不严格保证零ISI；不同分数chip路径需要各自采样相位，不能对混合信号统一取一个相位后宣称全部Finger不变。
- 公共接收匹配滤波可以共用；按路径选相位/插值/抽取应在各Finger接口处理。Search参考也应匹配实际成形后波形。
- 抽取目的为保留检测样本，不是重建全部过采样波形；不能仅凭“已匹配滤波”便保证任意抽取无混叠无损失。
- 过采样后噪声方差取决于脉冲归一化和采样率约定，不能未说明定义就简单乘4。
- `docs/design/filter-plan.md` 尚未建立。用户当前授权的是迁移，不应未经新指示就实现整个滤波阶段。

## 目录不一致与后续事项

- 当前实际材料/周报/结果在根目录 `material/`、`submit/`、`results/`，均Git忽略。此次直接同步至远端，未上传GitHub。
- 代码和 docs 多数仍引用 `matlab/results/`，旧结果实际已移到根目录 `results/`。这是已知不一致，尚未修改。重新运行扫描会写入旧代码指定的 `matlab/results/`，不要把两份数据混淆或覆盖。
- 四倍过采样滤波实现前，应写明能量归一化、噪声口径、滤波状态/批次尾部、47样本时间补偿、路径各自采样相位及验收方式。
- 后续定点、RTL、瑞利动态信道、频偏、采样时钟误差、跟踪与重捕获尚未实施。

## 远端验证

远端 MATLAB 为 `/usr/local/MATLAB/R2025b/bin/matlab`。2026-11-03 在远端项目目录执行并通过：

```bash
matlab -batch "addpath('matlab/baseline'); verify_baseline; clear cfg; addpath('matlab/syncrake'); verify_syncrake;"
```

这次验证覆盖编码约定、PN/Walsh、同步连续状态、无噪声业务恢复、路径搜索、导频H误差容限和噪声可复现性；未重跑整条BER扫描。

## 远端续接

```bash
cd ~/projects/cdma
codex resume 01a07552-77e9-7522-8c44-32acbe3a6d82 -C "$PWD"
```

若需重新理解进度，先读本文件及当前 AGENTS.md，再按任务读取设计决策与对应源码。

## 迁移完成记录

- 代码提交与 GitHub main 一致：`2a192dfe8ec92dd3ec3f74d8dcf4b04958418646`。
- 5024 个项目资料文件共 837530783 字节逐文件 SHA-256 校验通过。
- Codex 原会话已通过原生 thread/resume 加载，恢复 121 个历史回合，工作目录为远端项目目录。
- 远端 baseline、syncrake 验证脚本均已通过。
- Git 工作树干净；已为本仓库设置原有提交身份，不改变全局 Git 配置。
- 后续实施以本远端目录为准。
