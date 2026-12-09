#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
. "$ROOT/scripts/eda_env.sh"
cd "$ROOT"

RTL="rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v"

iverilog -g2012 -I rtl -o "$OUT/tb_sync_fifo.vvp" \
  $RTL tb/tb_sync_fifo.v
vvp "$OUT/tb_sync_fifo.vvp" | tee "$OUT/sim.log"
grep -q "TB_PASS" "$OUT/sim.log"

iverilog -g2012 -I rtl -o "$OUT/tb_level_marks.vvp" \
  $RTL tb/tb_level_marks.v
vvp "$OUT/tb_level_marks.vvp" | tee "$OUT/marks.log"
grep -q "MARKS_PASS" "$OUT/marks.log"

# 半字交错拼装纪律专项（两档 × 正反序矩阵、翻面重打对调、乙直写隔离、
# VCD 两半到达沿可分、无锁存由 run_synth.sh 统一检查）
sh "$ROOT/scripts/run_half.sh"

echo "SIM_SUITE_PASS" | tee -a "$OUT/sim.log"
