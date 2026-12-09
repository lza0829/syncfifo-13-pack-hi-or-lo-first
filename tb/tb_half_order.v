`timescale 1ns/1ps
// tb_half_order.v
// 半字交错到达 × 拼装纪律翻面 的专项对拍。
//
// 覆盖题目要求（每一项都有可被 harness/half_check.py 独立核对的日志行）：
//   1) 两档纪律（disc=0 高半先到 / disc=1 低半先到）× 正反两种到达序，
//      同一对半字 A=1234、B=5678 各跑一轮，轮次独立、结论不串档；
//   2) 纪律翻面后用同一到达序重打同一交错对，对外入队整字高低半对调；
//   3) 正反到达之后，在甲活动之间夹乙队列的整字宽度直接写入，
//      乙只按自己的直写评分板核对，甲改纪律不得改写乙的直写结果；
//   4) 甲、乙两条队列分别排空，pop 出的整字与各自期望序列逐笔一致；
//   5) 两个半字到达 strobe 落在相隔多个时钟沿的独立脉冲上，
//      并 dump VCD 供 harness 解析“两半到达沿在波形上可分开”。
//
// 不包含空载直通、同址冲突（属另外的题，不并进来）。
module tb_half_order;
    localparam integer HALF_W = 16;
    localparam integer FULL_W = 32;
    localparam integer DEPTH  = 16;
    localparam integer ADDR_W = 4;

    // 同一对半字（两个可肉眼区分的十六进制半字）
    localparam [HALF_W-1:0] PAIR_A = 16'h1234;
    localparam [HALF_W-1:0] PAIR_B = 16'h5678;

    // 乙队列整字直写向量（与 data/fixtures/half_direct_truth.txt 一致）
    localparam [FULL_W-1:0] YI_W0 = 32'hD17E_0001;
    localparam [FULL_W-1:0] YI_W1 = 32'hD17E_0002;
    localparam [FULL_W-1:0] YI_W2 = 32'hD17E_0003;

    reg                  clk;
    reg                  rst_n;

    // 甲（半字拼装队列）接口
    reg                  jia_disc;
    reg                  jia_half_valid;
    reg  [HALF_W-1:0]    jia_half_data;
    reg                  jia_rd_en;
    wire [FULL_W-1:0]    jia_rd_data;
    wire                 jia_full;
    wire                 jia_empty;
    wire                 jia_almost_full;
    wire                 jia_almost_empty;
    wire [ADDR_W:0]      jia_level;
    wire                 jia_enq_valid;
    wire [FULL_W-1:0]    jia_enq_word;
    wire                 jia_pair_pending;
    wire [HALF_W-1:0]    jia_hold_half;

    // 乙（整字直写队列）接口
    reg                  yi_wr_en;
    reg  [FULL_W-1:0]    yi_wr_data;
    reg                  yi_rd_en;
    wire [FULL_W-1:0]    yi_rd_data;
    wire                 yi_full;
    wire                 yi_empty;
    wire                 yi_almost_full;
    wire                 yi_almost_empty;
    wire [ADDR_W:0]      yi_level;

    integer              errors;
    integer              enq_count;
    integer              beat_idx;
    integer              i;
    integer              jia_exp_n;
    integer              yi_exp_n;

    reg [FULL_W-1:0]    jia_exp_q [0:31];
    reg [FULL_W-1:0]    yi_exp_q  [0:31];

    // 保留矩阵四轮“实际对外入队整字”，用于翻面/反序对调关系断言
    reg [FULL_W-1:0]    w_hf_fwd;
    reg [FULL_W-1:0]    w_hf_rev;
    reg [FULL_W-1:0]    w_lf_fwd;
    reg [FULL_W-1:0]    w_lf_rev;
    reg [FULL_W-1:0]    w_lf_replay;
    reg [FULL_W-1:0]    w_hf_replay;

    half_order_top #(
        .HALF_W(HALF_W),
        .FULL_W(FULL_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .jia_disc         (jia_disc),
        .jia_half_valid   (jia_half_valid),
        .jia_half_data    (jia_half_data),
        .jia_rd_en        (jia_rd_en),
        .jia_rd_data      (jia_rd_data),
        .jia_full         (jia_full),
        .jia_empty        (jia_empty),
        .jia_almost_full   (jia_almost_full),
        .jia_almost_empty (jia_almost_empty),
        .jia_level        (jia_level),
        .jia_enq_valid    (jia_enq_valid),
        .jia_enq_word     (jia_enq_word),
        .jia_pair_pending  (jia_pair_pending),
        .jia_hold_half    (jia_hold_half),
        .yi_wr_en         (yi_wr_en),
        .yi_wr_data       (yi_wr_data),
        .yi_rd_en         (yi_rd_en),
        .yi_rd_data       (yi_rd_data),
        .yi_full          (yi_full),
        .yi_empty         (yi_empty),
        .yi_almost_full   (yi_almost_full),
        .yi_almost_empty  (yi_almost_empty),
        .yi_level         (yi_level)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 波形产物：两半到达沿必须能在 VCD 上分开（由 harness/half_check.py 解析）
    initial begin
        $dumpfile("data/runs/half_wave.vcd");
        $dumpvars(0, tb_half_order);
    end

    // 发送一个半字节拍：valid 只在捕获沿之后拉高，下一个捕获沿后撤销，
    // 相邻两个半字节拍之间至少隔一个完整空闲周期（见 run_round 的额外间隔）。
    task automatic send_half(input [HALF_W-1:0] d);
        begin
            @(posedge clk);
            #1;
            jia_half_valid = 1'b1;
            jia_half_data  = d;
            beat_idx       = beat_idx + 1;
            $display("HALF_ARRIVAL idx=%0d t=%0t data=%04h", beat_idx, $time, d);
            @(posedge clk); // DUT 在这个沿采样本半字
            #1;
            jia_half_valid = 1'b0;
            jia_half_data  = {HALF_W{1'b0}};
        end
    endtask

    // 跑一轮：设定纪律 -> 按 order 决定 A/B 谁先到 -> 发两半 ->
    // 在拼装器寄存输出有效时核对“对外入队整字”，并记入甲的期望队列。
    task automatic run_round(
        input  [255:0]    rid,
        input  integer     disc_v,   // 0=高半先到档 1=低半先到档
        input  integer     order_v, // 0=fwd(A 先 B 后) 1=rev(B 先 A 后)
        input  [HALF_W-1:0] va,
        input  [HALF_W-1:0] vb,
        output [FULL_W-1:0] got_out
    );
        reg [HALF_W-1:0] first_v;
        reg [HALF_W-1:0] second_v;
        reg [FULL_W-1:0] exp_word;
        integer          ok;
        begin
            jia_disc = disc_v[0];
            @(posedge clk);
            #1;

            if (order_v == 0) begin
                first_v  = va;
                second_v = vb;
            end else begin
                first_v  = vb;
                second_v = va;
            end

            // TB 侧黄金契约：与 data/fixtures/half_order_truth.txt 同式
            if (disc_v == 0)
                exp_word = {first_v, second_v}; // 高半先到档：先到者在高半
            else
                exp_word = {second_v, first_v}; // 低半先到档：先到者在低半

            $display("HALF_ROUND_BEGIN id=%0s disc=%0d order=%s first=%04h second=%04h",
                     rid, disc_v, (order_v == 0 ? "fwd" : "rev"), first_v, second_v);

            send_half(first_v);
            @(posedge clk); #1; // 两半之间再插一个空闲沿，保证波形沿可分
            send_half(second_v);

            // 第二个半字的捕获沿之后 #1，拼装器寄存输出已稳定
            ok = 1;
            if (jia_enq_valid !== 1'b1) begin
                $display("FAIL %0s: enq_valid not pulsed", rid);
                errors = errors + 1;
                ok = 0;
            end
            if (jia_enq_word !== exp_word) begin
                $display("FAIL %0s: enq word got=%08h exp=%08h",
                         rid, jia_enq_word, exp_word);
                errors = errors + 1;
                ok = 0;
            end
            got_out = jia_enq_word;

            $display("HALF_ENQ id=%0s disc=%0d order=%s first=%04h second=%04h got=%08h exp=%08h ok=%0d",
                     rid, disc_v, (order_v == 0 ? "fwd" : "rev"),
                     first_v, second_v, jia_enq_word, exp_word, ok);

            jia_exp_q[jia_exp_n] = exp_word;
            jia_exp_n = jia_exp_n + 1;
            enq_count = enq_count + 1;

            repeat (2) @(posedge clk);
            #1;
            $display("HALF_ROUND_END id=%0s ok=%0d", rid, ok);
        end
    endtask

    // 断言两个入队整字互为“高低半字面互换”
    task automatic check_swap(
        input [255:0]     tag,
        input [FULL_W-1:0] w1,
        input [FULL_W-1:0] w2
    );
        integer swapped;
        begin
            swapped = (w2 === {w1[HALF_W-1:0], w1[FULL_W-1:HALF_W]});
            if (!swapped) begin
                $display("FAIL swap relation tag=%0s w1=%08h w2=%08h", tag, w1, w2);
                errors = errors + 1;
            end
            $display("HALF_SWAP_CHECK tag=%0s w1=%08h w2=%08h half_swapped=%0d ok=%0d",
                     tag, w1, w2, swapped, swapped);
        end
    endtask

    // 乙队列整字直写一拍
    task automatic yi_push(input [FULL_W-1:0] d);
        begin
            @(posedge clk);
            #1;
            if (yi_full) begin
                $display("FAIL yi direct push while full word=%08h", d);
                errors = errors + 1;
            end else begin
                yi_wr_en   = 1'b1;
                yi_wr_data = d;
                @(posedge clk);
                #1;
                yi_wr_en   = 1'b0;
                yi_wr_data = {FULL_W{1'b0}};
                yi_exp_q[yi_exp_n] = d;
                yi_exp_n = yi_exp_n + 1;
                $display("HALF_YI_PUSH idx=%0d word=%08h yi_level=%0d",
                         yi_exp_n - 1, d, yi_level);
            end
        end
    endtask

    // 甲队列按序弹出并逐笔对拍
    task automatic jia_pop_check(input integer idx, input [FULL_W-1:0] exp);
        reg [FULL_W-1:0] saw;
        integer          ok;
        begin
            @(posedge clk);
            #1;
            if (jia_empty) begin
                $display("FAIL jia pop on empty idx=%0d exp=%08h", idx, exp);
                errors = errors + 1;
                $display("HALF_JIA_POP idx=%0d got=xxxxxxxx exp=%08h ok=0", idx, exp);
            end else begin
                saw = jia_rd_data;
                jia_rd_en = 1'b1;
                @(posedge clk);
                #1;
                jia_rd_en = 1'b0;
                ok = (saw === exp) ? 1 : 0;
                if (!ok) begin
                    $display("FAIL jia pop idx=%0d got=%08h exp=%08h", idx, saw, exp);
                    errors = errors + 1;
                end
                $display("HALF_JIA_POP idx=%0d got=%08h exp=%08h ok=%0d",
                         idx, saw, exp, ok);
            end
        end
    endtask

    // 乙队列按序弹出并逐笔对拍
    task automatic yi_pop_check(input integer idx, input [FULL_W-1:0] exp);
        reg [FULL_W-1:0] saw;
        integer          ok;
        begin
            @(posedge clk);
            #1;
            if (yi_empty) begin
                $display("FAIL yi pop on empty idx=%0d exp=%08h", idx, exp);
                errors = errors + 1;
                $display("HALF_YI_POP idx=%0d got=xxxxxxxx exp=%08h ok=0", idx, exp);
            end else begin
                saw = yi_rd_data;
                yi_rd_en = 1'b1;
                @(posedge clk);
                #1;
                yi_rd_en = 1'b0;
                ok = (saw === exp) ? 1 : 0;
                if (!ok) begin
                    $display("FAIL yi pop idx=%0d got=%08h exp=%08h", idx, saw, exp);
                    errors = errors + 1;
                end
                $display("HALF_YI_POP idx=%0d got=%08h exp=%08h ok=%0d",
                         idx, saw, exp, ok);
            end
        end
    endtask

    initial begin
        errors    = 0;
        enq_count = 0;
        beat_idx  = 0;
        jia_exp_n = 0;
        yi_exp_n  = 0;

        jia_disc        = 1'b0;
        jia_half_valid  = 1'b0;
        jia_half_data   = {HALF_W{1'b0}};
        jia_rd_en       = 1'b0;
        yi_wr_en        = 1'b0;
        yi_wr_data      = {FULL_W{1'b0}};
        yi_rd_en        = 1'b0;
        rst_n           = 1'b0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #1;

        // ===== Phase B：两档纪律 × 正反到达序，同一对半字各跑一轮 =====
        run_round("HF_FWD",   0, 0, PAIR_A, PAIR_B, w_hf_fwd);
        run_round("HF_REV",   0, 1, PAIR_A, PAIR_B, w_hf_rev);
        run_round("LF_FWD",   1, 0, PAIR_A, PAIR_B, w_lf_fwd);
        run_round("LF_REV",   1, 1, PAIR_A, PAIR_B, w_lf_rev);

        // 完整 2×2 关系网格：同一到达序翻面纪律 -> 对调；
        // 同一纪律把到达序反过来 -> 对调。四个格子两两构成两条对调边。
        check_swap("DISC_FLIP_FWD",    w_hf_fwd, w_lf_fwd);
        check_swap("DISC_FLIP_REV",    w_hf_rev, w_lf_rev);
        check_swap("ORDER_REVERSE_HF", w_hf_fwd, w_hf_rev);
        check_swap("ORDER_REVERSE_LF", w_lf_fwd, w_lf_rev);

        // 矩阵期间乙队列不应收到任何直写，水位必须保持 0
        @(posedge clk);
        #1;
        if (yi_level !== 0 || yi_empty !== 1'b1) begin
            $display("FAIL yi contaminated during half matrix level=%0d empty=%b",
                     yi_level, yi_empty);
            errors = errors + 1;
        end
        $display("HALF_YI_ISOLATION phase=matrix level=%0d empty=%b ok=%0d",
                 yi_level, yi_empty, ((yi_level == 0) && (yi_empty === 1'b1)));

        // ===== Phase C：正反到达之后，夹乙整字直写；甲再次翻面重打同一对 =====
        $display("HALF_DIRECT_SEGMENT_BEGIN");
        yi_push(YI_W0); // 乙直写第 0 笔

        run_round("LF_REPLAY", 1, 0, PAIR_A, PAIR_B, w_lf_replay); // 翻到低半先到重打

        yi_push(YI_W1); // 乙直写第 1 笔，夹在两次甲拼装活动之间

        run_round("HF_REPLAY", 0, 0, PAIR_A, PAIR_B, w_hf_replay); // 翻回高半先到重打

        yi_push(YI_W2); // 乙直写第 2 笔
        $display("HALF_DIRECT_SEGMENT_END yi_writes=%0d", yi_exp_n);

        // 纪律翻面后重打同一交错对：入队整字必须对调；
        // 且这两次重打夹在乙直写之间，甲的纪律变化不得波及乙。
        check_swap("REPLAY_FLIP_AFTER_DIRECT", w_hf_fwd,    w_lf_replay);
        check_swap("REPLAY_FLIP_BACK",         w_lf_fwd,    w_hf_replay);

        @(posedge clk);
        #1;
        if (yi_level != yi_exp_n) begin
            $display("FAIL yi level=%0d expected writes=%0d", yi_level, yi_exp_n);
            errors = errors + 1;
        end
        $display("HALF_YI_ISOLATION phase=direct level=%0d writes=%0d ok=%0d",
                 yi_level, yi_exp_n, (yi_level == yi_exp_n));

        // ===== Phase D：排空甲，逐笔对拍 6 个入队整字 =====
        @(posedge clk);
        #1;
        $display("HALF_JIA_LEVEL level=%0d expected=%0d full=%b empty=%b pending=%b",
                 jia_level, jia_exp_n, jia_full, jia_empty, jia_pair_pending);
        if (jia_level != jia_exp_n) begin
            $display("FAIL jia level=%0d expected=%0d", jia_level, jia_exp_n);
            errors = errors + 1;
        end
        for (i = 0; i < jia_exp_n; i = i + 1)
            jia_pop_check(i, jia_exp_q[i]);
        @(posedge clk);
        #1;
        if (!jia_empty || jia_level != 0) begin
            $display("FAIL jia not drained level=%0d empty=%b", jia_level, jia_empty);
            errors = errors + 1;
        end
        $display("HALF_JIA_DRAINED pops=%0d empty=%b", jia_exp_n, jia_empty);

        // ===== Phase E：排空乙，逐笔对拍 3 个整字直写结果 =====
        @(posedge clk);
        #1;
        $display("HALF_YI_LEVEL level=%0d expected=%0d full=%b empty=%b",
                 yi_level, yi_exp_n, yi_full, yi_empty);
        if (yi_level != yi_exp_n) begin
            $display("FAIL yi level before drain=%0d expected=%0d", yi_level, yi_exp_n);
            errors = errors + 1;
        end
        for (i = 0; i < yi_exp_n; i = i + 1)
            yi_pop_check(i, yi_exp_q[i]);
        @(posedge clk);
        #1;
        if (!yi_empty || yi_level != 0) begin
            $display("FAIL yi not drained level=%0d empty=%b", yi_level, yi_empty);
            errors = errors + 1;
        end
        $display("HALF_YI_DRAINED pops=%0d empty=%b", yi_exp_n, yi_empty);

        if (errors == 0) begin
            $display("HALF_SWAP_ALL_OK");
            $display("HALF_ORDER_PASS rounds=6 arrivals=%0d jia_enq=%0d jia_pops=%0d yi_pops=%0d",
                     beat_idx, enq_count, jia_exp_n, yi_exp_n);
        end else begin
            $display("HALF_ORDER_FAIL errors=%0d rounds=6 arrivals=%0d", errors, beat_idx);
        end
        $finish;
    end
endmodule
