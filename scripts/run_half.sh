#!/bin/sh
# 半字交错拼装纪律专项：编译 -> 仿真 -> 独立对拍/波形沿检查。
# 产物：data/runs/half.log、data/runs/half_wave.vcd、
#       data/runs/tb_half_order.vvp。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
. "$ROOT/scripts/eda_env.sh"
cd "$ROOT"

iverilog -g2012 -I rtl -o "$OUT/tb_half_order.vvp" \
    rtl/half_assembler.v \
    rtl/half_word_queue.v \
    rtl/half_order_top.v \
    rtl/fifo_mem.v \
    rtl/fifo_ptr.v \
    rtl/fifo_flags.v \
    rtl/sync_fifo.v \
    tb/tb_half_order.v

vvp "$OUT/tb_half_order.vvp" 2>&1 | tee "$OUT/half.log"
grep -q "HALF_ORDER_PASS" "$OUT/half.log"

# 独立 Python 对拍：夹具矩阵 + 互换关系 + 甲乙队列 + VCD 到达沿分离
python3 "$ROOT/harness/half_check.py" >> "$OUT/half.log" 2>&1
grep -q "HALF_CHECK_PASS" "$OUT/half.log"

echo "HALF_SUITE_PASS" | tee -a "$OUT/half.log"
