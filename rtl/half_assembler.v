// half_assembler.v
// 半字交错到达拼装器：把两个 HALF_W 半字节拍拼成一个 FULL_W 整字并入队。
//
// 拼装纪律由 disc 端口选择（“纪律翻面”只改这一档，不动整字直写路径）：
//   disc = 1'b0  高半先到档（HIGH_FIRST 权威）：
//                  先到的半字占据整字高半，后到的半字占据低半；
//                  第一半先锁存在 first_half 中“只能等”，第二半到达才拼满。
//                  入队整字 = {first_half, half_data}
//   disc = 1'b1  低半先到档（LOW_FIRST 权威）：
//                  先到的半字占据整字低半，后到的半字占据高半；
//                  入队整字 = {half_data, first_half}
//
// 同一对半字以相同到达序重打时，翻面 disc 会让入队整字的高低半字面互换；
// 同一档内把到达序反过来，拼出的整字同样对半互换。
//
// 所有状态均为时钟寄存器，enq_valid/enq_word 为寄存输出，
// assembled 只是纯连线拼接 + 二选一，不存在组合反馈，综合不会推断锁存器。
`ifndef HALF_ASSEMBLER_V
`define HALF_ASSEMBLER_V
module half_assembler #(
    parameter integer HALF_W = 16,
    parameter integer FULL_W = 32
) (
    input  wire                  clk,
    input  wire                  rst_n,
    // 拼装纪律档：0 = 高半先到权威，1 = 低半先到权威
    input  wire                  disc,
    // 半字到达 strobe：每个脉冲一个半字，两个半字必须落在不同时钟沿
    input  wire                  half_valid,
    input  wire [HALF_W-1:0]     half_data,
    // 对外入队观测口（同时直接驱动后级整字队列的写口）
    output reg                   enq_valid,
    output reg  [FULL_W-1:0]     enq_word,
    // 波形可观测：第一半已到、正在等第二半；以及被锁住的那半个字
    output wire                  pair_pending,
    output wire [HALF_W-1:0]     hold_half
);

    reg                   have_first;
    reg [HALF_W-1:0]      first_half;

    assign pair_pending = have_first;
    assign hold_half    = first_half;

    // 按当前纪律决定两个到达半字在整字中的位置（纯组合拼接）。
    wire [FULL_W-1:0] assembled_word;
    assign assembled_word = disc
        ? {half_data, first_half}   // 低半先到：先到者在低 16 位
        : {first_half, half_data};  // 高半先到：先到者在高 16 位

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            have_first <= 1'b0;
            first_half <= {HALF_W{1'b0}};
            enq_valid  <= 1'b0;
            enq_word   <= {FULL_W{1'b0}};
        end else begin
            // 入队脉冲默认只拉高一个周期
            enq_valid <= 1'b0;

            if (half_valid) begin
                if (!have_first) begin
                    // 第一半到达：锁存等待，不拼字、不入队
                    first_half <= half_data;
                    have_first  <= 1'b1;
                end else begin
                    // 第二半到达：拼满整字，产生一拍入队脉冲
                    enq_word   <= assembled_word;
                    enq_valid  <= 1'b1;
                    have_first <= 1'b0;
                end
            end
        end
    end
endmodule
`endif
