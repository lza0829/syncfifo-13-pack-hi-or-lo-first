# 纹深（syncfifo）

同步队列器件观测台：波形仿真通过 ∧ 综合无锁存器 ∧ 读写对拍与满空灯位一致。

## 目录

- `rtl/` 器件与参数头（存储体、指针、灯位、顶层）
- `tb/` 主激励 + 水位刻度激励
- `scripts/` 仿真 / 综合 / 刻度脚本
- `harness/` 合取门禁与日志解析
- `backend/` 控制面（只回摘要字段）
- `frontend/` 中文观测页
- `data/fixtures/` 水位真值与用例名
- `data/runs/` 运行日志（挂载卷）

## 起栈

```bash
docker compose up -d --build
```

- 观测页 http://127.0.0.1:9800
- 控制面 http://127.0.0.1:14800/api/health

## 导航

器件一览 · 波形节选 · 读写对拍 · 满空灯位 · 水位刻度 · 半字拼装 · 综合体检 · 合取总评 · 对照说明

## 半字交错拼装专项

`rtl/half_assembler.v`（纪律可翻：`disc=0` 高半先到档 / `disc=1` 低半先到档）
+ `rtl/half_word_queue.v`（甲队列，拼装后写入 32 位 `sync_fifo`）
+ `rtl/half_order_top.v`（甲 + 乙整字直写队列并列）；激励 `tb/tb_half_order.v`，
独立对拍与 VCD 到达沿检查在 `harness/half_check.py`，真值夹具在
`data/fixtures/half_order_truth.txt` 与 `half_direct_truth.txt`。

```bash
sh scripts/run_half.sh   # 半字矩阵/翻面/直写隔离 + 波形沿分离
sh scripts/run_sim.sh    # 原六组对拍 + 水位刻度 + 半字专项
sh scripts/run_synth.sh  # sync_fifo 与 half_order_top 双顶层无锁存检查
```
