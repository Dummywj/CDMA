# 定点与浮点批扫描的多进程执行器

## 范围与推荐配置

步骤 4 逐层位宽扫描入口为 `matlab/fixed/fixed_sweep.m`。默认 4 个独立 MATLAB 进程（根据本机实测吞吐量，由协调者确认从原要求的 6 调整为 4），上限 8，全部以 `nice -n 10`、`-singleCompThread` 启动，同时把 OMP、MKL、OpenBLAS 线程上限设为 1，并通过 taskset 将每个 worker 绑定到不同物理核心的一个逻辑 CPU（读取 Linux topology，避免选中 SMT 兄弟）。启动期 JVM 辅助线程也不能突破每个 worker 一个逻辑 CPU 的限制。不依赖 Parallel Computing Toolbox，没有 C++/MEX，没有上游阶段缓存，没有修改数值运算库。每批仍从发送数据起完整执行链路。

## 使用方法

在仓库根目录启动 MATLAB：

```matlab
addpath('matlab/fixed');
job.configs = {struct('pathDelays',[2;7]), struct('pathDelays',[2;7.5])};
job.ebno = [-2 0 2];
job.batches = 200;
job.mode = 'fixed';
job.outputDir = 'results/fixed/width-baseline';
r = fixed_sweep(job); % workers=4, shardSize=10
```

`configs` 是 `init_syncrake` 参数结构的 cell 数组。未指定 `shaping/searcherMode` 时使用 `true/'hw'`；`fixed` 模式没有提供开关结构时启用全部八阶段。显式提供 `fixed` 时，未列出的阶段依照原 `fixed_config` 规则关闭。`fx` 可传入各格式组和 `nodes` 覆盖，适合步骤 4 每次只改变一个层的参数。

```matlab
job.configs = {struct('pathDelays',[2;7], ...
    'fixed',struct('ADC',true), 'fx',struct('signal',fx_fmt(20,14)))};
job.outputDir = 'results/fixed/adc20';
r = fixed_sweep(job,'workers',4,'shardSize',5);
job.mode = 'float'; % 强制全部定点开关关闭
job.outputDir = 'results/fixed/float-reference';
r = fixed_sweep(job,'workers',6);
```

每个输出目录对应一份固定 job。修改格式、种子、批数、扫描点或 shardSize 时使用新目录；同一目录可改变 worker 数量后续跑。用户配置必须可保存到 MAT 文件，随机种子不得超过 uint32 范围，单点最多 100000 批。

## 分片、种子与合并

按照 configs 外循环、Eb/N0 内循环形成点序号，每点按连续的零起始批号划分 shard。worker 以轮转方式领取若干 shard，进程在这些 shard 间复用，但不复用任何批次的上游数值结果。

沿用生产 `syncrake_step` 的显式 RandStream：发送位种子 `cfg.seed + batch`，噪声种子 `cfg.seed + 100000 + cfg.noiseSeedOffset + batch`。默认 `seedPolicy='point'` 将噪声 offset 设为 `(point-1)*100000`，不同点的发送数据仍有意配对；种子只取决于配置与点/批索引，不依赖 worker、shard 或执行顺序。改变点的排列会改变默认噪声种子；要维持旧实验输入，采用 `seedPolicy='legacy'`，使用配置中的 offset（默认 0）。206 批验证采用 legacy，与旧验收相同。

worker 保存每批完整译码位、Searcher 决策、误码计数、完整溢出表，以及 identity 模式的逐节点误差三元组。合并固定按照点、批号递增归约，浮点误差平方和也逐批按原顺序相加，不按 shard 预先聚合，避免浮点结合次序变化。

- `result.mat` 的 `result` 为可 `isequaln` 比较的数值结果，不含运行耗时。
- `ber.csv` 使用既有扫描器的 `EbNo_dB/BitErrors/Bits/BER/SyncLocks/Batches/SyncLockRate` 列；多个配置的行按上述顺序排列。
- `batch-results.csv` 是不含耗时的逐批表，额外包含 Point、溢出数。
- `batches.csv` 保持 `verify_fixed_integration` 的六列结构，包含实际 FloatSeconds、FixedSeconds，因此耗时列不会跨运行逐位相同。
- identity 模式另输出原格式的 `errors.csv`、`errors.mat` 和 `overflow-last.csv`。

位相同性针对数值结构和数值 CSV，不要求 MAT 文件头的日期字节、日志或计时信息相同。单线程浮点归约可能与旧多线程黄金数组末位不同，因此本验证比较同为单线程的串行和并行结果；206 批仍严格比较实际译码位和四个 Searcher 判决字段。

## 续跑与故障

每个 shard 先保存 `shard_XXXXXX.mat.tmp`，完成后同目录 rename 为 `.mat`。只有最终 `.mat` 被认为已完成；`.tmp` 不参与合并。续跑校验 manifest 的完整配置和分片方式，已完成 shard 会打印 SKIP；损坏的 `.mat` 会报错，应检查后删除该 shard 再重跑。不要在续跑期间修改生产数值源代码；manifest 校验参数，不对源码版本签名。

每次调用生成独立的 `logs/时间戳/worker-N.log`、`.time`、`workers.csv`、`resources.json`。worker 非零退出会打印其日志路径和末尾内容，主入口失败而不会合并不完整结果；修复环境问题后重复相同调用即可续跑。已经完成的 shard 保留。

输出目录 `.runner.lock` 防止两个 runner 同时改写。正常退出或 MATLAB 异常会清理锁；父进程遭 SIGKILL 后，应先确认其 Python 和全部 MATLAB 子进程已退出，再手工删除锁目录，不可直接抢锁。Python 被中断会终止它自己的各 worker 进程组并等待退出。

## 验收与测量

复现命令：

```sh
nice -n 10 matlab -singleCompThread -batch "addpath('matlab/fixed');verify_fixed_parallel('smoke');verify_fixed_parallel('benchmark');verify_fixed_parallel('identity')"
```

`smoke` 对 fixed/float 比较 N=1、shardSize=3 与 N=6、shardSize=2，并对 fixed 以 N=4 续跑；全部比较 `isequaln(result)`。benchmark 为 C 信道、全定点宽格式、−2/0/2 dB 各 200 批，各 N 使用独立目录，顺序运行避免相互争抢。identity 为 C/D、各 3 批无噪声与 0/2 dB 各 50 批，共 206 批。

原始证据保存在 `results/fixed/parallel/`（不进 git）。GNU time 的峰值 RSS 包含 MATLAB 进程生命周期，CPU 时间含启动开销；池 wall time 包含 worker 启动及保存，不含调用方初始化/最终合并。`/proc/stat` 以一秒间隔计算整机忙碌的逻辑 CPU 当量，含本任务以外应用，不能等同于 OS 的 runnable load average；worker 的 CPU 当量由全部 user+system 时间除池 wall time 得到。

### 完整数值验收

| 项目 | 结果 |
| --- | --- |
| 固定点 N=1 / shard=3 与 N=6 / shard=2，8 批 | `isequaln(result)` PASS |
| 浮点 N=1 / shard=3 与 N=6 / shard=2，8 批 | `isequaln(result)` PASS |
| 同目录改用 N=4 续跑 | 全部 shard 跳过，结果完全相同 |
| 完整 600 批 N=1/4/6/8 | 全部 `isequaln(result)`，含译码位、连续决策值、完整溢出表及 BER |
| identity 模式 4 批，N=1/shard=2 与 N=6/shard=1 | 完整结果及逐批误差归约 `isequaln` PASS |
| 原始串行 `fixed_batch` 直接对照 | 完整译码位、决策数组、溢出表相同 |
| 强制 shard 写盘失败 | worker 非零退出并报告日志；其他完成 shard 保留 |
| 故障解除后续跑、仅留 `.tmp` 后续跑 | 正确重算缺片，全部数值恢复一致 |
| workers=9、续跑修改批数 | 均拒绝执行 |
| 206 批宽格式与浮点对照 | 0 译码差异、0 Searcher 决策差异、0 溢出，305.58 秒 |

| 信道 | 无噪声批数 | 0 dB 批数 | 2 dB 批数 | 译码差异 / 判决差异 / 溢出 |
| --- | ---: | ---: | ---: | --- |
| C：[2;7] | 3 | 50 | 50 | 0 / 0 / 0 |
| D：[2;7.5] | 3 | 50 | 50 | 0 / 0 / 0 |

206 批采用 `seed=20261018`、legacy 噪声 offset，与原集成验收批号完全一致。生产源代码和浮点黄金数据未修改。

### 600 批正式基准

机器为 AMD Ryzen 7 8845HS，8 物理核 / 16 线程，内存 28.22 GiB。没有并行运行其他本任务仿真。所有 worker 的 nice 值至少为 10；本次从 nice=10 的 MATLAB 调用，子进程叠加 nice 后实际为 19。

| worker 数 | 池 wall / s | 相对 N=1 加速 | 吞吐量 / 批每秒 | `fixed_batch` 平均 / s | worker CPU 当量 | 整机忙碌 CPU 平均 / 峰值 |
| ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1 | 1289.540 | 1.000× | 0.4653 | 2.134 | 0.997 | 1.332 / 2.812 |
| 4 | 718.522 | 1.795× | 0.8350 | 4.671 | 3.931 | 4.348 / 7.589 |
| 6 | 887.892 | 1.452× | 0.6758 | 8.760 | 5.960 | 6.478 / 8.307 |
| 8 | 968.717 | 1.331× | 0.6194 | 12.285 | 7.633 | 8.409 / 12.080 |

整机峰值包含其他应用的一秒短峰；例如 N=8 本任务最多占 8 个指定逻辑 CPU，整机曾达到 12.08/16，未饱和。调用方 MATLAB 等待 system 时几乎不计算。API 不限制其他程序的负载，因此不能承诺任意外部负载下整机永远低于某个占用率。

每行数组按 worker 编号排列，CPU=进程 user+system 时间/进程 wall（100% 表示一个逻辑 CPU）；RSS 单位 GiB：

| N | 每 worker CPU / % | 每 worker 峰值 RSS / GiB |
| ---: | --- | --- |
| 1 | 99.77 | 1.180 |
| 4 | 99.71, 99.86, 99.56, 99.68 | 1.163, 1.145, 1.190, 1.168 |
| 6 | 99.76, 99.62, 99.72, 99.74, 99.56, 99.78 | 1.158, 1.159, 1.183, 1.158, 1.151, 1.200 |
| 8 | 99.88, 99.92, 99.90, 96.37, 99.56, 99.69, 99.64, 99.77 | 1.185, 1.123, 1.173, 1.175, 1.166, 1.153, 1.174, 1.157 |

按峰值之和估算 6 worker 约 7.01 GiB、8 worker 约 9.31 GiB（RSS 含共享页，求和偏保守），另给调用方 MATLAB、结果归并和系统应用预留内存。28 GiB 机器对本工作量足够；扩大 cfg 数组或保存额外轨迹时需重新测量。

### 扩展效率诊断

| N | 每 worker 批数 | worker wall 减逐批计算之和 / s | 最早至最晚 worker 退出差 / s |
| ---: | --- | --- | ---: |
| 1 | 600 | 8.37 | 0 |
| 4 | 每个 150 | 6.51–8.98 | 17.00 |
| 6 | 每个 100 | 7.89–9.95 | 4.74 |
| 8 | 前四个 80，后四个 70 | 6.84–12.35 | 80.84 |

非批次开销上界包含 MATLAB 启动、读取/保存、报告和退出，总共约 7–12 秒，不是主要瓶颈。每个 worker 在整个扫描中只启动一个 MATLAB，循环处理多个 shard。N=6 的尾部差仅 4.74 秒且任务均分，动态队列或增大片大小不能消除其平均每批 8.76 秒的主要开销。N=8 有 60 片不能被 8 整除的尾部损失，但即使理想均衡，其总计算时间/8 已约 921 秒，仍慢于 N=4 的 719 秒；不为小的尾部改善增加锁与抢占队列复杂度。

`lscpu -e=CPU,CORE,SOCKET` 确认 CPU 0..7 分别属于物理核 0..7，SMT 兄弟为 (0,8)、(1,9)…(7,15)。本次绑定 0..N-1，未误绑 SMT 兄弟。worker 的 CPU 占用约 100%，说明不是等待调度导致的大量空闲，但 CPU 忙碌也包含等待内存的流水线停顿。整机平均比 worker 当量高约 0.3–0.8 个逻辑 CPU；浏览器、IDE 等其他应用存在，短峰已包含在资源表中，不能称作完全空闲机器。

本轮 N=8 报告的分配核心平均频率 4522 MHz，温度均值 94.98°C / 峰值 95.63°C。N=6 运行中单次采样约 4756 MHz / 94.5°C。`amd_pstate=active`、governor=`powersave`、EPP=`performance`；`powerprofilesctl` 和 ACPI platform_profile 不可用。`perf_event_paranoid=4` 拒绝硬件计数器读取，没有修改系统权限设置。

FIR 每批对约 393k 样本做 48 次全数组遍历并创建多个临时数组，多进程同时进行会增加共享缓存和 DRAM 流量；这是合理的瓶颈候选，**未用带宽计数器证明饱和**。温度接近 95°C，也不能排除封装功耗/热限制；CPU 报告 MHz 不是有效执行频率和功耗测量，不能凭高 MHz 断言没有节流。下面配对短测补充同一输入、不同进程数的耗时与温度数据。

后续候选为 FIR 分块：每块 4–16k 样本、携带 47 样本历史，每块遍历全部抽头。该项超出本任务范围，未实施；即使最终样本一致，调用顺序变化也可能影响 `fx_log.FirstOccurrence` 及 trace 流顺序，必须设计日志顺序语义并重新通过 `verify_fx_integer` 和完整链路 trace，不能仅以 BER 一致作为证明。


### 配对频率、温度及默认值选择

同为 C、0 dB、24 批、shardSize=1，依次运行 N=1/2/3/4/6/8；全部 `isequaln(result)`。批数能被所有 N 整除，消除尾部分片不均。各进程一直复用，shardSize=1 不代表每批重启 MATLAB。频率/温度包含启动与尾部空闲，频率均值不是仅计算期的有效频率。

| N | wall / s | 吞吐量 / 批每秒 | 平均计算时间 / 批秒 | 核心报告频率均值 / MHz | 温度均值 / 峰值 °C |
| ---: | ---: | ---: | ---: | ---: | --- |
| 1 | 68.078 | 0.3525 | 2.557 | 4735 | 94.84 / 95.88 |
| 2 | 45.056 | 0.5327 | 3.060 | 4546 | 92.67 / 95.38 |
| 3 | 40.055 | 0.5992 | 3.827 | 4220 | 93.19 / 95.88 |
| 4 | 38.054 | 0.6307 | 4.744 | 4273 | 93.12 / 95.88 |
| 6 | 38.078 | 0.6303 | 7.161 | 4272 | 93.85 / 95.75 |
| 8 | 38.106 | 0.6298 | 9.783 | 4297 | 94.35 / 95.62 |

短测中 N=4/6/8 几乎相同，6/8 消耗更多核心且温度更高；N=3 比 N=4 慢约 5%，温度没有明显优势。600 批长测 N=4 的吞吐量比 N=6 高 23.6%、比 N=8 高 34.8%。因此最终 API 默认 **4 worker**；用户仍可指定 1..8，硬上限 8 不变。这是当前机器和当前全定点 FIR 负载的选择，不保证其他配置也以 4 最优。

上述全部运行的温度峰值都接近 95°C，包括单进程；短测前机器已经持续运行长基准，没有冷机/随机化重复试验。这些证据排除“只因 N=6 启动慢”的解释，但不能严格隔离热稳态、功耗与内存带宽。没有改变系统电源模式或热管理设置。

补充 N=2、−2/0/2 dB 各 20 批共 60 批，逐批与 N=1 完整基准对应记录完全相同；wall=92.119 秒、吞吐量=0.6513 批/秒、平均计算=2.850 秒/批，温度均值/峰值=95.34/95.88°C。

补充测试入口：`verify_fixed_parallel('robustness')`、`verify_fixed_parallel('clocks')`、`verify_fixed_parallel('diagnose')`；robustness 依赖 smoke 产物，diagnose 依赖 benchmark 产物。所有原始运行记录保留在 `logs/时间戳/`；目录顶层 resources.json 表示最近一次调用，续跑后应读取对应首次运行的日志目录来复核基准。

默认参数实调用验证：不提供 workers、以原 shardSize 续跑 24 批，实际资源记录 workers=4，数值结果保持一致。所有生产入口和验收脚本通过 MATLAB Code Analyzer；Python 通过语法检查，`git diff --check` 无新增空白错误。本任务未提交 git，也未修改 docs/ 或数值库。
