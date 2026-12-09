"""半字交错拼装专项的独立对拍与波形检查。

三层核对，任一层打架都判失败（供 scripts/run_half.sh 与 harness.suite 使用）：

1. 日志横幅：tb_half_order 必须打印 HALF_ORDER_PASS；
2. 矩阵对拍：data/fixtures/half_order_truth.txt 是独立真值，逐轮比对
   TB 打印的 HALF_ENQ 对外入队整字（got/exp/ok），并核对翻面/反序的
   HALF_SWAP_CHECK、甲乙队列的 HALF_JIA_POP / HALF_YI_POP 与乙直写真值；
3. 波形沿分开：解析 data/runs/half_wave.vcd 中 TB 顶层 jia_half_valid 的
   上升沿，确认 12 个半字到达脉冲成对落在不同时刻、对间隔 >= 9ns
   （时钟周期 10ns，激励实际间隔约 20~30ns）。

直接运行：python3 harness/half_check.py   （成功打印 HALF_CHECK_PASS，退出码 0）
"""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import Dict, List, Optional, Tuple

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"
FIX = ROOT / "data" / "fixtures"

ENQ_RE = re.compile(
    r"HALF_ENQ\s+id=(?P<id>\S+)\s+disc=(?P<disc>[01])\s+order=(?P<order>\w+)\s+"
    r"first=(?P<first>[0-9a-fA-F]{4})\s+second=(?P<second>[0-9a-fA-F]{4})\s+"
    r"got=(?P<got>[0-9a-fA-F]{8})\s+exp=(?P<exp>[0-9a-fA-F]{8})\s+ok=(?P<ok>[01])"
)
SWAP_RE = re.compile(r"HALF_SWAP_CHECK\s+tag=(\S+).*?half_swapped=([01])\s+ok=([01])")
POP_RE = re.compile(
    r"HALF_(?P<q>JIA|YI)_POP\s+idx=(?P<idx>\d+)\s+got=(?P<got>[0-9a-fA-F]{8}|x+)\s+"
    r"exp=(?P<exp>[0-9a-fA-F]{8})\s+ok=(?P<ok>[01])"
)
ISOLATION_RE = re.compile(r"HALF_YI_ISOLATION\s+phase=(\w+).*?ok=([01])")
ARRIVAL_RE = re.compile(r"HALF_ARRIVAL\s+idx=(\d+)\s+t=(\d+)\s+data=([0-9a-fA-F]{4})")

DISC_NAME = {"0": "高半先到", "1": "低半先到"}
ORDER_NAME = {"fwd": "正序(A先)", "rev": "反序(B先)"}

# 6 轮 × 2 半字 = 12 个到达脉冲
EXPECTED_ARRIVALS = 12
MIN_PAIR_GAP_NS = 9.0  # 一个 10ns 时钟周期以内视为“沿没分开”


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def load_matrix_truth() -> List[dict]:
    rows: List[dict] = []
    path = FIX / "half_order_truth.txt"
    if not path.is_file():
        return rows
    for ln in read_text(path).splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split()
        if len(parts) != 6:
            continue
        rid, disc, order, first, second, word = parts
        rows.append({
            "id": rid,
            "disc": disc,
            "order": order,
            "first": first.lower(),
            "second": second.lower(),
            "word": word.lower(),
        })
    return rows


def load_direct_truth() -> List[str]:
    words: List[str] = []
    path = FIX / "half_direct_truth.txt"
    if not path.is_file():
        return words
    for ln in read_text(path).splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split()
        if len(parts) >= 2:
            words.append(parts[1].lower())
    return words


def parse_enq(log: str) -> Dict[str, dict]:
    out: Dict[str, dict] = {}
    for m in ENQ_RE.finditer(log):
        out[m.group("id")] = m.groupdict()
    return out


def parse_vcd_half_rises(vcd_path: Path) -> Tuple[Optional[List[float]], str]:
    """返回 TB 顶层 jia_half_valid 的上升沿时间列表（ns）与诊断信息。

    Icarus 会把同一物理网络在各层级端口上的别名声明复用同一个 VCD id
    （TB reg、dut 端口、u_jia/u_assembler 端口可能都是 id ``4``），
    因此 id -> 声明列表，而不是 id -> 单个名字。
    """
    if not vcd_path.is_file():
        return None, f"缺少波形文件 {vcd_path}"
    text = read_text(vcd_path)

    scale_ns = 1.0
    m = re.search(r"\$timescale\s+(\d+)\s*([a-zA-Z]+)\s*\$end", text)
    if m:
        unit_factor = {
            "s": 1e9, "ms": 1e6, "us": 1e3, "ns": 1.0, "ps": 1e-3, "fs": 1e-6,
        }
        scale_ns = int(m.group(1)) * unit_factor.get(m.group(2), 1.0)

    scope: List[str] = []
    decls: Dict[str, List[Tuple[str, Tuple[str, ...]]]] = {}
    rises_by_id: Dict[str, List[float]] = {}
    last_val: Dict[str, str] = {}
    cur_time_ns = 0.0
    definitions_done = False

    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("$scope"):
            sm = re.match(r"\$scope\s+module\s+(\S+)\s*\$end", line)
            if sm:
                scope.append(sm.group(1))
            continue
        if line.startswith("$upscope"):
            if scope:
                scope.pop()
            continue
        if line.startswith("$var"):
            parts = line.split()
            # $var <type> <width> <id> <name> [msb:lsb] $end
            if len(parts) >= 6:
                vid = parts[3]
                name = parts[4]
                decls.setdefault(vid, []).append((name, tuple(scope)))
                rises_by_id.setdefault(vid, [])
            continue
        if line.startswith("$enddefinitions"):
            definitions_done = True
            continue
        if line.startswith("#"):
            try:
                cur_time_ns = int(line[1:]) * scale_ns
            except ValueError:
                pass
            continue
        if not definitions_done:
            continue
        # 标量值变化：<value 0/1/x/z><id>，无空白；向量变化形如 b... id 忽略
        if len(line) >= 2 and line[0] in "01xzXZ":
            val = line[0]
            vid = line[1:]
            if vid not in decls:
                continue
            old = last_val.get(vid, "0")
            if val == "1" and old == "0":
                rises_by_id[vid].append(cur_time_ns)
            last_val[vid] = val

    target_ids = [
        vid for vid, ds in decls.items()
        if any(name == "jia_half_valid" for name, _sc in ds)
    ]
    if not target_ids:
        return None, "VCD 中未找到 jia_half_valid 信号"

    def scope_rank(vid: str) -> Tuple[int, int]:
        scopes = [sc for name, sc in decls[vid] if name == "jia_half_valid"]
        if ("tb_half_order",) in scopes:
            return (0, 0)
        return (1, min(len(s) for s in scopes))

    target_ids.sort(key=scope_rank)
    tid = target_ids[0]
    rises = rises_by_id.get(tid, [])
    if not rises:
        return None, f"jia_half_valid（id={tid}）没有上升沿"
    alias = ";".join(f"{n}@{'/'.join(sc) or '?'}" for n, sc in decls[tid])
    return rises, f"vcd_id={tid} 别名声明[{alias}] 上升沿={len(rises)}"


def wave_check(log: str) -> Tuple[bool, List[str], dict]:
    lines: List[str] = []
    vcd = RUNS / "half_wave.vcd"
    rises, diag = parse_vcd_half_rises(vcd)
    arrival_log_n = len(ARRIVAL_RE.findall(log))

    if rises is None:
        return False, [f"波形沿检查失败：{diag}"], {"rise_n": 0, "gaps": []}

    gaps = [round(rises[k + 1] - rises[k], 3) for k in range(0, len(rises) - 1, 2)]
    distinct_times = len({round(t, 6) for t in rises})
    n_ok = len(rises) == EXPECTED_ARRIVALS
    gap_ok = all(g >= MIN_PAIR_GAP_NS for g in gaps) and len(gaps) == EXPECTED_ARRIVALS // 2
    log_ok = arrival_log_n == EXPECTED_ARRIVALS

    ok = n_ok and gap_ok and distinct_times == len(rises) and log_ok
    lines.append(
        f"VCD 到达沿：{diag}，日志 HALF_ARRIVAL={arrival_log_n}"
    )
    lines.append(
        f"成对间隔(ns)={gaps}，最小={min(gaps) if gaps else 'NA'}ns，"
        f"要求每对 >= {MIN_PAIR_GAP_NS:g}ns 且时刻互不相同"
    )
    lines.append(
        f"HALF_WAVE_EDGE_CHECK arrivals={len(rises)} pairs={len(gaps)} "
        f"distinct={distinct_times} separated={1 if gap_ok else 0} ok={1 if ok else 0}"
    )
    return ok, lines, {"rise_n": len(rises), "gaps": gaps}


def evaluate() -> Tuple[bool, List[str], List[List[str]], dict]:
    log = read_text(RUNS / "half.log")
    lines: List[str] = []
    table: List[List[str]] = []
    details: dict = {}
    ok = True

    if not log:
        return False, ["缺少 data/runs/half.log（请先跑 scripts/run_half.sh）"], [], details

    banner_ok = ("HALF_ORDER_PASS" in log) and ("HALF_ORDER_FAIL" not in log)
    lines.append(f"TB 总横幅：{'HALF_ORDER_PASS' if banner_ok else '缺失/失败'}")
    ok = ok and banner_ok

    # ---- 矩阵逐轮对拍（夹具真值 vs TB 对外入队整字） ----
    truth = load_matrix_truth()
    enq = parse_enq(log)
    matrix_all = True
    for r in truth:
        e = enq.get(r["id"])
        if e is None:
            match = False
            got = "----"
        else:
            got = e["got"].lower()
            match = (
                e["got"].lower() == r["word"]
                and e["exp"].lower() == r["word"]
                and e["ok"] == "1"
                and e["disc"] == r["disc"]
                and e["order"] == r["order"]
                and e["first"].lower() == r["first"]
                and e["second"].lower() == r["second"]
            )
        matrix_all = matrix_all and match
        table.append([
            r["id"],
            DISC_NAME.get(r["disc"], r["disc"]),
            ORDER_NAME.get(r["order"], r["order"]),
            r["first"].upper(),
            r["second"].upper(),
            r["word"].upper(),
            "过" if match else "错",
        ])
    ok = ok and matrix_all and bool(truth)
    lines.append(f"矩阵对拍：{len(truth)} 轮，全部与 half_order_truth.txt 一致={matrix_all}")
    details["matrix_ok"] = matrix_all

    # ---- 翻面/反序互换关系 ----
    swap_rows = SWAP_RE.findall(log)
    swap_ok = len(swap_rows) >= 6 and all(s[2] == "1" and s[1] == "1" for s in swap_rows)
    ok = ok and swap_ok
    lines.append(f"对调关系 HALF_SWAP_CHECK：{len(swap_rows)} 条，全部 half_swapped=1/ok=1 -> {swap_ok}")

    # ---- 甲队列排空逐笔 ----
    jia_pops = [m for m in POP_RE.finditer(log) if m.group("q") == "JIA"]
    jia_ok = len(jia_pops) == 6 and all(m.group("ok") == "1" for m in jia_pops)
    ok = ok and jia_ok
    lines.append(f"甲队列弹出对拍：{len(jia_pops)} 笔（期望 6），全部一致={jia_ok}")

    # ---- 乙队列直写隔离：弹出序列必须等于直写真值 ----
    yi_truth = load_direct_truth()
    yi_pops = [m for m in POP_RE.finditer(log) if m.group("q") == "YI"]
    yi_seq_ok = (
        len(yi_pops) == len(yi_truth) == 3
        and all(m.group("ok") == "1" for m in yi_pops)
        and [m.group("got").lower() for m in yi_pops] == yi_truth
    )
    ok = ok and yi_seq_ok
    lines.append(
        f"乙队列整字直写：{len(yi_pops)} 笔，弹出序列="
        f"{[m.group('got').upper() for m in yi_pops]} 真值={[w.upper() for w in yi_truth]} -> {yi_seq_ok}"
    )

    # ---- 隔离灯位/水位行 ----
    iso = ISOLATION_RE.findall(log)
    iso_ok = len(iso) >= 2 and all(v == "1" for _phase, v in iso)
    ok = ok and iso_ok
    lines.append(f"甲乙隔离水位行：{len(iso)} 条全部 ok=1 -> {iso_ok}")

    # ---- 波形沿分开 ----
    wave_ok, wave_lines, wave_detail = wave_check(log)
    ok = ok and wave_ok
    lines.extend(wave_lines)
    details["wave"] = wave_detail

    details["ok"] = ok
    return ok, lines, table, details


def half_view() -> dict:
    """供 harness.suite / 后端 /api/half 使用的 UI 载荷。"""
    ok, lines, table, _details = evaluate()
    return {
        "title": "半字拼装",
        "summary": "两档纪律×正反到达序矩阵对拍、翻面重打对调、乙直写隔离与波形沿分离"
        if ok else "半字拼装专项未通过（见条目与日志）",
        "lines": lines or ["（尚未运行半字拼装激励，请先跑波形节选）"],
        "table": {
            "headers": ["轮次", "拼装纪律", "到达序", "首半", "次半", "入队整字", "核对"],
            "rows": table,
        },
        "ok": bool(ok),
    }


def main() -> int:
    ok, lines, _table, _details = evaluate()
    for ln in lines:
        print(ln)
    if ok:
        print("HALF_CHECK_PASS matrix=swap=direct=isolation=wave_edges all agree")
        return 0
    print("HALF_CHECK_FAIL see data/runs/half.log and data/runs/half_wave.vcd")
    return 1


if __name__ == "__main__":
    sys.exit(main())
