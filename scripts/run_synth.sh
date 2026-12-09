#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
. "$ROOT/scripts/eda_env.sh"
cd "$ROOT"

# 既有同步队列顶层（8 位参数头默认档 + 通用 RTL）
yosys -Q -p "
  read_verilog -I rtl rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v
  hierarchy -check -top sync_fifo
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth.log"

# 本题半字拼装集成顶层：甲 half_word_queue(half_assembler + 32 位 sync_fifo)
# 与乙 32 位整字直写 sync_fifo 一并综合，同样做锁存器体检。
yosys -Q -p "
  read_verilog -I rtl rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v \
    rtl/half_assembler.v rtl/half_word_queue.v rtl/half_order_top.v
  hierarchy -check -top half_order_top
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee -a "$OUT/synth.log"

if grep -E "\\$_DLATCH|\\$dlatch" "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL latch_markers_present" | tee -a "$OUT/synth.log"
  exit 1
fi

# Positive latch wording without an explicit zero-latch excuse.
if grep -Ei "inferred latch|latches were inferred" "$OUT/synth.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL inferred_latch_wording" | tee -a "$OUT/synth.log"
  exit 1
fi

# 额外确认半字顶层确实被综合且包含拼装器
if ! grep -q "half_order_top" "$OUT/synth.log" || ! grep -q "half_assembler" "$OUT/synth.log"; then
  echo "SYNTH_FAIL half_top_missing" | tee -a "$OUT/synth.log"
  exit 1
fi

echo "SYNTH_PASS no_latch_markers (sync_fifo + half_order_top)" | tee -a "$OUT/synth.log"
