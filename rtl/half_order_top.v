// half_order_top.v
// 本题集成顶层：
//   甲队列 u_jia —— 半字交错到达 -> 按 disc 纪律拼装 -> 32 位整字入队；
//   乙队列 u_yi  —— 32 位整字宽度直接写入的 sync_fifo，直写路径本题不动。
// 两条队列实例独立、存储独立、评分板独立：甲翻转拼装纪律只改 u_jia 的
// 拼装映射，不可能改写乙队列的整字直写结果。
//
// 综合脚本以本模块为 -top 做无锁存检查。
`ifndef HALF_ORDER_TOP_V
`define HALF_ORDER_TOP_V
module half_order_top #(
    parameter integer HALF_W = 16,
    parameter integer FULL_W = 32,
    parameter integer DEPTH  = 16,
    parameter integer ADDR_W = 4
) (
    input  wire                  clk,
    input  wire                  rst_n,

    // ---- 甲：半字交错拼装侧 ----
    input  wire                  jia_disc,        // 0=高半先到档 1=低半先到档
    input  wire                  jia_half_valid,
    input  wire [HALF_W-1:0]     jia_half_data,
    input  wire                  jia_rd_en,
    output wire [FULL_W-1:0]     jia_rd_data,
    output wire                  jia_full,
    output wire                  jia_empty,
    output wire                  jia_almost_full,
    output wire                  jia_almost_empty,
    output wire [ADDR_W:0]       jia_level,
    output wire                  jia_enq_valid,
    output wire [FULL_W-1:0]     jia_enq_word,
    output wire                  jia_pair_pending,
    output wire [HALF_W-1:0]     jia_hold_half,

    // ---- 乙：整字宽度直接写入侧（原 sync_fifo，未改路径） ----
    input  wire                  yi_wr_en,
    input  wire [FULL_W-1:0]     yi_wr_data,
    input  wire                  yi_rd_en,
    output wire [FULL_W-1:0]     yi_rd_data,
    output wire                  yi_full,
    output wire                  yi_empty,
    output wire                  yi_almost_full,
    output wire                  yi_almost_empty,
    output wire [ADDR_W:0]       yi_level
);

    half_word_queue #(
        .HALF_W(HALF_W),
        .FULL_W(FULL_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_jia (
        .clk           (clk),
        .rst_n         (rst_n),
        .disc          (jia_disc),
        .half_valid    (jia_half_valid),
        .half_data     (jia_half_data),
        .rd_en         (jia_rd_en),
        .rd_data       (jia_rd_data),
        .full          (jia_full),
        .empty         (jia_empty),
        .almost_full   (jia_almost_full),
        .almost_empty  (jia_almost_empty),
        .level         (jia_level),
        .enq_valid     (jia_enq_valid),
        .enq_word      (jia_enq_word),
        .pair_pending  (jia_pair_pending),
        .hold_half     (jia_hold_half)
    );

    // 乙队列：整字宽度直接写入，参数化到 32 位，RTL 本体与既有 8 位用例
    // 共用同一份 rtl/sync_fifo.v，行为不做任何本题相关改动。
    sync_fifo #(
        .DATA_W(FULL_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_yi (
        .clk         (clk),
        .rst_n       (rst_n),
        .wr_en       (yi_wr_en),
        .wr_data     (yi_wr_data),
        .rd_en       (yi_rd_en),
        .rd_data     (yi_rd_data),
        .full        (yi_full),
        .empty       (yi_empty),
        .almost_full (yi_almost_full),
        .almost_empty(yi_almost_empty),
        .level       (yi_level)
    );

endmodule
`endif
