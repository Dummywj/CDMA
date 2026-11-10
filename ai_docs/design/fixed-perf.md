# 定点库性能优化：整数表示与精确性证明

## 结果与范围

本次仅实现 MATLAB 内部整数节点与精确性证明，不使用 MEX、C++、`parfor`，不缓存上游仿真结果。公开物理 double API 和 Simulink 阶段接口保持兼容；节点名、舍入、逐步饱和/回绕及完整溢出日志保持原语义。

完整验收数据见下文。冻结参考位于 `matlab/fixed/legacy/`，来自提交 `a11fc50f836de4460835e3783b0f73d3c9eb11a9`；仅增加验证用 trace 仪表，目录 README 明确禁止加入生产路径。

## 表示与兼容边界

`fx_value` 是内部值对象，保存整数 double 数组 `q`、格式 `fmt` 与各实虚分量绝对值的上界 `bound`。物理值为 `q * 2^-fmt.F`。`fx_node(x,fmt,name)` 在浮点输入边界量化，`double(node)` 在阶段输出边界恢复物理值。整数节点的切片、转置、共轭和 reshape 保留格式与保守范围上界，不重做逐元素二进制分解。

`fx_add/sub/mul/cmul/abs2/quant/shift/acc` 保持原参数和默认值。传入普通 double 时执行原兼容路径；传入内部节点时调用整数内核。无格式的整数常量可按 F=0 接入，其他未携带格式的浮点输入回退动态路径。不要将内部值对象暴露给原 Simulink 接口；`fx_value(q,fmt,bound)` 是内部构造接口，要求调用者提供已经精确计算的整数负载与有效格式，上界参数由库内部传递。

已迁移 FIR、Searcher 的相关/能量运算、ADC 检测及恢复、发射端合成和扩频、导频估计及 Rake 内部节点。跨生产阶段、最终比较器和诊断数组仍是兼容的物理 double；比较器没有引入新的浮点判决算法。Viterbi 的度量本来就是 F=0 的整数 double，本次保持其经验证的实现。

复数不仅需要保留 I/Q 数值，还必须保留 MATLAB 的复数存储标记。虚部恰好量化成零时，`fx_pack` 和 `double(fx_value)` 仍保持该标记，防止 `.re/.im` 日志退化为单个实数节点。

## 证明顺序和整数边界

先尝试声明格式界，再尝试数组范围界，最后执行旧动态算法。数组最大分量绝对值在节点创建时扫描一次，切片复用保守上界；没有逐元素 `log2`、最低有效位提取或指数恢复检查。为保持旧库的限制，中间整数绝对值要求**严格小于 `2^53`**；不是允许等于该值。

证明中以 `uint64` 做标量乘加，避免在判断边界时先发生 double 舍入。超过 `uint64` 的饱和结果仍远大于 `2^53`，只会拒绝快速路径。证明通过后才执行 double 整数向量运算。量化缩放和舍入保留额外一单位保守余量，因此部分实际安全的边界输入会回退，不会静默舍弃低位。

设 A、B 为实虚分量的绝对整数界，Fa、Fb 为小数位数：

| 运算 | 整数运算与充分证明 | 不能证明时 |
| --- | --- | --- |
| quant | 保持原 q，按 F 差移位；放大后的界及舍入余量小于 `2^53` | 原 `fx_quant` 检查 |
| add/sub | F=max(Fa,Fb)，证明 `A*2^(F-Fa)+B*2^(F-Fb)<2^53`，再对齐整数相加减 | 原 `fx_exact` 对齐最简二进制整数 |
| real mul | F=Fa+Fb，证明 `A*B<2^53` | 原 dyadic 乘法；仍可能抛出原 `fx:Exactness` |
| cmul | 四次实乘、两次加减；双方复数时证明 `2*A*B<2^53`，任一方实数时只需 `A*B` | 原完整复乘检查，不允许用相消掩盖超限 |
| abs2 | F=2Fa，证明 `2*A^2<2^53` | 原两次平方及加法检查 |
| shift | 修改整数节点的 F 再量化；新 F 不在 0..52 时回退 | 原乘二次幂与检查 |
| acc fast | 输入对齐输出网格，`N*A<2^53` 且正负最坏前缀均在输出范围内 | 逐项调用有证明的整数 add；仍不能证明则逐项动态回退 |
| acc sequential | 每一步独立证明、舍入并处理溢出 | 同上，绝不把最终总和替代逐步饱和 |

声明界采用 `2^(W-signed)` 的保守绝对值界，因而对应位宽相加、对齐后加一位、累加增加 `ceil(log2 N)` 位的常见规则。默认 38 位 signal 与 25 位 coef 无法只靠声明界证明乘法；实际数组范围界通过后仍可使用快速整数内核。这一回退证明方式已由协调者明确批准。

舍入以整数的二次幂商和小数余数比较实现：floor 向下，round 半数向正无穷，convergent 半数向偶数。I/Q 单独量化；溢出检查始终在舍入后、饱和/回绕前执行。`fx_log` 原实现未改，Count、TotalSamples、FirstOccurrence 的顺序和含义不变。

## FIR 与累加实现

FIR 保留 48 抽头顺序，每抽头处理整段样本：整数乘积 → 乘积节点量化 → 整数寄存器相加 → 累加节点量化。输出节点最后再量化。没有用单次 `filter/conv` 代替，因为乘积舍入以及逐次饱和通常不满足交换或结合律。

输入、系数和各输出节点的 q 保持整数；抽头循环外取出全部节点格式。默认宽格式实际记录 `tx.fir.product` 和 `mf.product` 各 48 次 range 路径，两个 `.acc` 各 48 次 format 路径。严格模式才恢复原每元素动态证明。

长相关器在充分界证明通过时只需要最终整数 `sum`，而不分配完整 `cumsum`。仅验证 trace 开启时额外生成全部前缀，核对每一个累加器状态；生产基准关闭 trace。没有缓存上一批或上游阶段。

## strict、路径统计与逐节点验证

```matlab
addpath('matlab/fixed');
fx_strict(false);             % 默认值；允许格式/范围证明
fx_debug('reset');
% 执行固定链路
paths = fx_debug('report');   % Node / Path / Calls

fx_strict(true);              % 内部算术强制回到旧动态检查
% 执行相同回归
fx_strict(false);             % 开关独立于 fx_log_reset，完成后显式恢复
```

路径包括 format、range、dynamic、boundary、strict。复数整数运算的基础节点名路径适用于其 `.re/.im` 两个输出，分量累加器则分别记录。Calls 是路径执行次数，不是样本数；复乘的旧动态路径可能包含多个部分运算。boundary 表示公开量化输入边界的原检查，不能解释成纯静态内核。

`fx_trace('start')` 开启仅用于验证的逐节点 SHA-256 流。它按节点累计每次量化结果、每步累加器前缀及元素数，不保存庞大的全部 FIR 中间数组。新旧完整链路同时比较 12 个阶段数组的 `isequaln`、83 个内部流的元素数和摘要，以及 83 行溢出表全部字段。trace 默认关闭，不纳入耗时基准。

## 验证证据

| 项目 | 结果 |
| --- | --- |
| `verify_fx_lib` | PASS，4,800,000 个独立 int64 参考用例 |
| `verify_fx_integer` | PASS，996 组操作配置，含窄/宽、signed/unsigned、三种舍入、两种溢出、实复数、异刻度、隐式扩展、空轴、strict 与错误路径；输出及完整日志一致 |
| 新旧完整链路，默认宽格式 | 12 阶段数组、83 内部流、83 行完整溢出表一致；0 次溢出 |
| 新旧完整链路，窄格式 | 同上，实际 2,710,568 次溢出，首次溢出序号也一致 |
| strict 完整链路，宽/窄 | 均与冻结旧库一致，包括全部内部流和溢出表 |
| `verify_vit` | PASS，2000 frames/point；float/soft 对 vitdec、归一化、平局及位宽扫描通过 |
| Syncrake 验证 | `verify_syncrake`、shaping、integer_timing、hwsearch、hwarchive 全部通过 |
| 18 份黄金数据 | 原数组及固定文件头后的字节逐位一致 |
| 最终版本 206 批宽格式 | PASS：C/D 各 3 批无噪声、0/2 dB 各 50 批；0 译码差异、0 Searcher 判决差异、0 溢出；四个 MATLAB 进程退出码均为 0 |

窄格式使用 signal/soft=s(8,6)、coef=s(10,8)、acc/energy=s(30,6)，保持长累加器可用，同时真实触发 ADC、MF、解扩及 Walsh 节点饱和。它仅用于验证溢出语义，不是推荐的链路格式。

最终 206 批采用种子 20261018，与原集成验收相同；每批实际断言 Searcher 的 lock、tau1、tau2、strongestTau、完整译码位以及零溢出，无噪声还要求与发送位完全一致。

| 信道 | 无噪声 | 0 dB | 2 dB | 译码差异 / 判决差异 / 溢出 |
| --- | ---: | ---: | ---: | --- |
| C：[2;7] | 3 | 50 | 50 | 0 / 0 / 0 |
| D：[2;7.5] | 3 | 50 | 50 | 0 / 0 / 0 |

关键控制台证据：

```text
verify_fx_lib PASS: hand cases, complex, unsigned, register overflow, exactness guards, fast equivalence; 4800000 randomized int64-reference cases.
verify_fx_integer PASS: 996 old/new operation cases, narrow/wide signed/unsigned, all rounding/overflow modes, values/errors and complete overflow logs.
Chain new narrow=0: 12 stage arrays, 83 overflow nodes, 83 internal streams, overflows=0, 9.090 s PASS
Chain new narrow=1: 12 stage arrays, 83 overflow nodes, 83 internal streams, overflows=2710568, 8.579 s PASS
Chain strict narrow=0: 12 stage arrays, 83 overflow nodes, 83 internal streams, overflows=0, 19.999 s PASS
Chain strict narrow=1: 12 stage arrays, 83 overflow nodes, 83 internal streams, overflows=2710568, 20.285 s PASS
Code Analyzer: 0 issues; verify_vit PASS (2000 frames/point)
Golden: 18 batches saved; existing arrays compared bit-exact.
Wide identity: 53 batches passed, zero bit differences and overflows. [C: Inf/0]
Wide identity: 50 batches passed, zero bit differences and overflows. [C: 2]
Wide identity: 53 batches passed, zero bit differences and overflows. [D: Inf/0]
Wide identity: 50 batches passed, zero bit differences and overflows. [D: 2]
Strict dynamic fx_exact calls: 2961
```

上面 Chain 秒数包含完整节点摘要和前缀验证，不能用作生产基准；实际基准见下一节。

## 单线程耗时与 profile

最终基准：**旧定点 12.688138 秒/批 → 新定点 2.408899 秒/批，加速 5.27 倍**。同次浮点平均 0.082393 秒/批，新定点仍为浮点的约 29.24 倍。原任务记录 14.85 秒/批属于先前运行，本表使用相同进程、相同输入重新测得的旧库作为分母。

| 批号 | float / s | old fixed / s | new fixed / s |
| --- | ---: | ---: | ---: |
| 0 | 0.094955 | 13.571293 | 2.491461 |
| 1 | 0.075287 | 12.549120 | 2.364143 |
| 2 | 0.076938 | 11.944002 | 2.371092 |
| 平均 | 0.082393 | 12.688138 | 2.408899 |

C、2 dB、三批全部为单线程，无其他本任务 MATLAB 进程竞争。每批同时断言新旧完整阶段数组、溢出表一致，以及译码与浮点一致。trace 关闭。

下表是新实现 profile 的前十项 **TotalTime（包含子调用）**，不能将各行相加；profile 自身也有开销。

| 函数 | 调用数 | TotalTime / s |
| --- | ---: | ---: |
| `benchmark_fixed` | 1 | 3.006179 |
| `fixed_batch` | 1 | 2.992320 |
| `syncrake_step` | 17 | 2.600142 |
| `fixed_fir` | 2 | 2.327789 |
| `fixed/private/fx_integer` | 363 | 2.203864 |
| `fixed/private/fx_integer_quant` | 729 | 1.269002 |
| `fx_add` | 98 | 1.085722 |
| `fx_mul` | 105 | 0.907253 |
| `syncrake_hwsearch` | 1 | 0.367187 |
| `fixed_search` | 1 | 0.366722 |

strict profile 实测 **2961 次 `fx_exact` 调用**，证明开关确实执行动态检查；宽/窄 trace 均与旧库一致。

剩余成本以 FIR 的乘积/寄存器量化和数组读写为主，`fx_integer_quant` 包含舍入、饱和/回绕、溢出布尔数组及范围扫描；Searcher 约 0.367 秒。移除 dyadic 检查并不消除逐抽头量化本身。

后续步骤 2 可以在独立批次或独立扫描点并行，提升总吞吐率；复用已确认不受扫描参数影响的上游结果可降低参数扫描成本，但这不等于单批链路延迟改善，需显式规定缓存依赖。步骤 3 的 MEX 可融合整数乘加、舍入、溢出计数及上界更新，减少 MATLAB 临时数组和解释调用；仍必须保留逐抽头顺序、I/Q 日志与严格回归。当前没有实现这两步，也没有对其加速倍数作未测量的承诺。

## 复现与产物

```matlab
addpath('matlab/fixed');
verify_fx_lib;
verify_fx_integer;
verify_fx_perf('old');
verify_fx_perf('new');
verify_fx_perf('strict');
verify_vit;
benchmark_fixed;
verify_fixed_integration(50,[7 7.5],[Inf 0 2],'results/fixed/perf/identity');
```

其余回归入口在 `matlab/syncrake/`。旧版比较入口会使用冻结目录，不能把该目录长期放在生产路径首位；`init_syncrake` 会恢复生产路径，基准还会显式移除旧路径。

原始记录位于 `results/fixed/perf/`（不进 git）：`random_final.log`、`final_validation.log`、`library_vit.log`、`syncrake.log`、`chain_old.log`、`chain_final.log`、`chain_*.mat`、`paths_*.csv`、`identity/`（合并的 `batches.csv` 共 206 行，分场景保留误差表）、`identity_c0.log`、`identity_c2.log`、`identity_d0.log`、`identity_d2.log`、`benchmark.log`、`runtime.csv`、`profile-top10.csv`、`profile.mat` 和 `strict-profile.mat`。本报告保存关键证据，完整数组和 trace 留在本地结果目录。
