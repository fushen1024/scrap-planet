# BE · 07.4 本地调试帧窗

仅扩展 [Android 前台采样](../../INTERFACES.md#android-前台与采样) 的本地 `performance_window` 和 `SCRAP_PERF`。不启用正式包采样，不改存档、手势、面板或网络。原清单 07.4 真机压力、温升和长时运行仍**未测**。

- 约 10 秒连续前台玩法为一窗。按相邻主循环采样时刻计算，非显示器呈现时间。原帧数、时长、平均 FPS、P95、最长帧及 `stage_peak_ms` 的窗内含义不变；`p50_ms` 同样按最近秩取值。
- `longest_frame_stage_peak_ms` 只列最长采样区间内各阶段单次调用的最大毫秒数，并列取首个区间。无已记录阶段时为 `{}`。各段不可相加推导帧时，也不证明卡顿原因。过界的 `arrival_view` 不是全过程。
- `road_crossings` 只计 `via=road`，`player_collects` 只计玩家拾取，不含设备。两项为全窗事件数。满窗终点也是下窗起点；暂停或进入面板丢弃未满窗，复采前的调用不计入新窗，避免工坊仍推进模拟时泄漏峰值。
- 每窗结束读取一次 Godot 静态内存当前值 `godot_static_bytes` 与进程历史峰值 `godot_static_peak_bytes`。只有当前值大于零且峰值不低于它才成对输出。不是单窗峰值、进程 PSS 或手机温度。

## 验证

AU `556c560` 隔离测试目录，Windows Godot 4.7.2。依次以 `--headless --fixed-fps 60 --path . --script res://tests/<名称>.gd` 运行：

- `test_performance_window`：旧版 8 通过、7 失败，修改后 15/15。注入 100 个区间，P50/P95/最长 = 10/20/1800 ms；全窗有预览、模拟、抵达和存档，最长区间只有抵达和模拟。另验跨窗并列、真实工坊重置、隔离 JSONL。
- 原 `test_android` 18/18（桌面事件模拟）、`test_dispatch_live` 32/32。
- 另在桌面无头调试主场景中仅由测试打开采样，限帧 60，不注入时钟。一个完整窗 602 个区间、10010.689 ms，日志和 JSONL 的 12 个指标一致。只验证记录链路，不作为设备帧率或性能验收。
