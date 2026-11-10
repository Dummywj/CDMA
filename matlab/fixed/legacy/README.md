# 冻结参考实现（仅用于回归）

来源：提交 `a11fc50f836de4460835e3783b0f73d3c9eb11a9` 的 `matlab/fixed/`，以及当时的 `syncrake_step.m`、`syncrake_hwdecision.m`。

此目录不应加入生产路径，也不要使用 `addpath(genpath('matlab'))`。`verify_fx_perf('old')` 和 `benchmark_fixed` 在参考运行期间临时置于路径首位。

唯一算术源码改动是验证仪表：`fx_quant` 在输出后调用 `fx_trace`，`fx_acc` 的快速路径在启用 trace 时记录已计算的全部前缀。仪表不改变任何数值、判决或溢出日志；默认关闭。副本保留旧动态精确性检查，禁止把本目录作为继续开发的库。
