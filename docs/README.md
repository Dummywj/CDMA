# 项目文档索引

## 教程

- [CDMA 无线数据传输项目的时代背景](tutorial/background.md)：说明蜂窝通信的容量压力、模拟与数字通信和多址方式的区别，以及这些问题与当前链路训练的关系。
- [CDMA 无线数据传输项目的实现路线](tutorial/route.md)：说明从规范冻结、浮点链路到定点、RTL 和硬件验证的基本步骤。
- [CDMA 链路定点化入门](tutorial/quant.md)：面向初学者解释定点化的意义与 Q 格式、对照成形链路图逐模块列出需要定点化的部分，并给出从定点运算库到逐层调试、BER 验收和 RTL 参考向量的可执行路线。

## 设计决策

- [帧长度选择](decisions/01-frame-length.md)：规定三个帧的长度信息，避免和简化模型产生冲突。
- [基线载荷定义](decisions/02-baseline-payload.md)：将教学基线业务帧固定为 192 个业务位，无 CRC、无尾零，并说明 BER 扫描约定。
- [定点化范围与验收口径](decisions/03-fixed-point-scope.md)：只做 MATLAB 与 RTL 仿真、以成形模式为基线、损失相对浮点链路（BER=1e-3 处 < 0.4 dB），Searcher 改为硬件友好形式并自写定点 Viterbi。

## 设计基线

- [浮点链路基线计划](design/baseline-plan.md)：规定单径 AWGN、理想同步和单支路接收的第一版验证范围，模型与脚本位于 `matlab/baseline/`。
- [基线仿真参数与序列定义](design/baseline-param.md)：记录业务、同步与导频序列的生成方式，以及 Walsh 码、卷积码、功率分配和 I/Q 短 PN 的默认参数与复现样例。
- [基线仿真结果](design/baseline-results.md)：平铺 Simulink 模型的 BER 结果和验证边界，仿真产物位于 `results/baseline/`。
- [同步与两径 Rake 实现计划](design/syncrake-plan.md)：规定同步信道建立时间、导频路径信道估计、双 Finger 和 Rake 合并的分阶段实现与验收方法。
- [同步与两径 Rake 仿真结果](design/syncrake-results.md)：记录同步搜索、导频信道估计、双 Finger 和 Rake 合并的浮点两径 AWGN 仿真结果。
- [同步与两径 Rake 修正说明](design/syncrake-fix.md)：用 Q 函数理论参照定位 BER 曲线异常，说明噪声种子和 Searcher 的修改，以及修正后每点 1000 批的 BER 结果。

- [同步与两径 Rake 的 IS-95 成形模式](design/syncrake-shaping.md)：说明可选 4 倍采样链路、整 chip 定时消融、A/B/C/D/D-int 的 1000 批 BER 对照；补充弱径相关峰偏移的无噪声/高 SNR 复核、相干能量交叉项、Searcher 精度与复现入口。
- [硬件友好 Searcher](design/searcher-hw.md)：基于导频的分段相干/非相干能量搜索（Nc=2048、M=48、T=2），无开方无除法；C-hw/D-hw 1000 批 BER 与原 Searcher 对照及差距归因，作为定点化的新浮点参考。
- [定点运算库](design/fixed-lib.md)：`matlab/fixed/` 中任意位宽定点量化、加减乘、复数乘、累加寄存器、移位与溢出统计函数的接口和语义，含 int64 参考交叉验证。
- [定点 Viterbi](design/fixed-viterbi.md)：自写 K=9、R=1/2 Viterbi，浮点模式与 q=3/4 量化软判决模式均与 vitdec 逐位一致，含平局规则、路径度量归一化与软值位数瀑布实验。
- [定点集成（步骤 0~3）](design/fixed-integration.md)：浮点黄金数据、逐节点定点开关与格式、二次幂 AGC 的 ADC、宽格式 206 批逐比特一致性验收与 2000 批节点范围统计。

## 图示

- [成形与分数 chip 定时 BER 对照](pic/syncrake-shaping-ber.svg)：比较单径基线、原两径 Rake、整 chip/半 chip 两径成形和禁用细定时的结果，并叠加理想卷积码与 MRC 参照。
- [两径相关峰偏移诊断](pic/syncrake-peak-bias.svg)：对照 C/D 的单径、双径同步、完整无噪声与逐批 6 dB 相关轮廓，说明强径旁瓣如何改变弱径相邻采样点的排序。
- [CDMA 通信链路图](pic/cdma-link.svg)：展示项目的发端、无线信道、同步、两径 Rake 收端和验证路径。
- [加入过采样与成形滤波的链路图](pic/cdma-link-filter.svg)：在现有链路上标出 4 倍上采样、IS-95 发端成形 FIR、接收匹配滤波、群时延补偿和选相位抽取，并说明各环节的作用。
- [成形滤波时域四阶段](pic/shaping-time.svg)：同一串码片依次经过 chip 速率样本、4 倍插零、48 抽头成形 FIR、接收匹配滤波与抽取，展示脉冲重叠与残余码间干扰。
- [成形滤波频域对比](pic/shaping-freq.svg)：对比仅插零、方波和 IS-95 成形 FIR 的功率谱，并叠加 590 kHz 通带、740 kHz 阻带规范模板。
- [成形脉冲与收发级联](pic/shaping-pulse.svg)：IS-95 FIR 冲激响应与匹配滤波级联后的整 chip 抽样值，量化残余码间干扰；三张图均由 `pic/make_shaping_svg.py` 按规范系数生成。

## 参考材料

- [材料索引](../material/README.md)：按文档整理的 Markdown、原件和图片。
