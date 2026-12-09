// half_word_queue.v
// 甲队列：半字交错拼装 -> 整字宽度同步队列。
// 拼装前端是 half_assembler（纪律可翻），后级存储直接复用本题不动的
// sync_fifo（DATA_W=FULL_W=32）。本模块只做接线与观测引出，
// 不修改 rtl/sync_fifo.v 及其子模块的任何既有行为。
`ifndef HALF_WORD_QUEUE_V
`define HALF_WORD_QUEUE_V
module half_word_queue #(
    parameter integer HALF_W = 16,
    parameter integer FULL_W = 32,
    parameter integer DEPTH  = 16,
    parameter integer ADDR_W = 4
) (
    input  wire                  clk,
    input  wire                  rst_n,
    // 拼装纪律翻面口（0=高半先到档，1=低半先到档）
    input  wire                  disc,
    input  wire                  half_valid,
    input  wire [HALF_W-1:0]     half_data,
    // 整字队列读口
    input  wire                  rd_en,
    output wire [FULL_W-1:0]     rd_data,
    // 队列灯位与水位（与原 sync_fifo 同源）
    output wire                  full,
    output wire                  empty,
    output wire                  almost_full,
    output wire                  almost_empty,
    output wire [ADDR_W:0]       level,
    // 对外入队整字观测：enq_valid 拉高的那一拍 enq_word 即拼出的入队整字
    output wire                  enq_valid,
    output wire [FULL_W-1:0]     enq_word,
    // 波形观测：第一半等待标志与被锁存的半字
    output wire                  pair_pending,
    output wire [HALF_W-1:0]     hold_half
);

    wire [FULL_W-1:0] q_wr_data;
    wire              q_wr_en;

    half_assembler #(
        .HALF_W(HALF_W),
        .FULL_W(FULL_W)
    ) u_assembler (
        .clk         (clk),
        .rst_n       (rst_n),
        .disc        (disc),
        .half_valid  (half_valid),
        .half_data   (half_data),
        .enq_valid   (q_wr_en),
        .enq_word    (q_wr_data),
        .pair_pending(pair_pending),
        .hold_half   (hold_half)
    );

    sync_fifo #(
        .DATA_W(FULL_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_queue (
        .clk         (clk),
        .rst_n       (rst_n),
        .wr_en       (q_wr_en),
        .wr_data     (q_wr_data),
        .rd_en       (rd_en),
        .rd_data     (rd_data),
        .full        (full),
        .empty       (empty),
        .almost_full (almost_full),
        .almost_empty(almost_empty),
        .level       (level)
    );

    // 对外入队观测口直接取拼装器的寄存输出，保证“对拍看到的入队整字”
    // 与真正写进队列的整字是同一条线上的同一个值。
    assign enq_valid = q_wr_en;
    assign enq_word  = q_wr_data;
endmodule
`endif
