`timescale 1ns / 1ps
// Snake game - Arty A7-35T - VGA 640x480@60Hz, 4 bit/kênh
module snake_top (
    input  wire        clk,        // 100 MHz
    input  wire        rst_n,      // nút RESET (active low)
    input  wire [3:0]  btn,        // BTN0..3
    input  wire [3:0]  sw,         // SW0..3
    output reg  [3:0]  vga_r,
    output reg  [3:0]  vga_g,
    output reg  [3:0]  vga_b,
    output reg         vga_hs,
    output reg         vga_vs,
    output wire [3:0]  led
);
    //------------------------------------------------------------------
    // Reset ð?ng b?
    //------------------------------------------------------------------
    reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) rst_sync <= {rst_sync[0], ~rst_n};
    wire rst = rst_sync[1];

    //------------------------------------------------------------------
    // Ch?ng rung nút và switch
    //------------------------------------------------------------------
    wire [3:0] btn_rise, btn_q, sw_q;
    genvar gi;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin : g_db
            debounce #(.CNT_MAX(1_000_000)) u_b (.clk(clk), .rst(rst), .din(btn[gi]),
                                                .q(btn_q[gi]), .rise(btn_rise[gi]));
            debounce #(.CNT_MAX(1_000_000)) u_s (.clk(clk), .rst(rst), .din(sw[gi]),
                                                .q(sw_q[gi]), .rise());
        end
    endgenerate

    wire [1:0] lvl     = sw_q[1:0];
    wire       wrap_en = sw_q[2];
    wire       pause   = sw_q[3];

    //------------------------------------------------------------------
    // H?ng s?
    //------------------------------------------------------------------
    localparam [3:0] ST_INIT_CLR  = 4'd0,  ST_INIT_BODY = 4'd1,
                     ST_FOOD_A    = 4'd2,  ST_FOOD_B    = 4'd3,  ST_FOOD_C = 4'd4,
                     ST_IDLE_WAIT = 4'd5,  ST_WAIT      = 4'd6,  ST_READ   = 4'd7,
                     ST_CHK       = 4'd8,  ST_CLR_TAIL  = 4'd9,  ST_SET_HEAD = 4'd10,
                     ST_OVER      = 4'd11;

    // m? k? t?
    localparam [5:0] C_NONE=0, C_SP=1, C_A=2, C_B=3, C_C=4, C_E=5, C_G=6, C_K=7, C_L=8,
                     C_M=9, C_N=10, C_O=11, C_P=12, C_R=13, C_S=14, C_T=15, C_U=16,
                     C_V=17, C_W=18, C_Y=19;   // ch? s? = 32 + d

    //------------------------------------------------------------------
    // Tr?ng thái game
    //------------------------------------------------------------------
    reg [3:0]  state = ST_INIT_CLR;
    reg [10:0] clr_cnt;
    reg [1:0]  body_k;
    reg [5:0]  hx, fx, cand_x;
    reg [4:0]  hy, fy, cand_y;
    reg [1:0]  dir, mdir;           // 0 lên, 1 ph?i, 2 xu?ng, 3 trái
    reg [9:0]  head_ptr, tail_ptr;
    reg        eat_r, idle_after_food;
    reg [24:0] tick_cnt;
    reg [26:0] lock;
    reg [3:0]  sh, st, so;          // ði?m (BCD)
    reg [3:0]  bh, bt, bo;          // ði?m cao nh?t (BCD)
    reg [15:0] lfsr = 16'hACE1;
    reg [25:0] blink_cnt;

    always @(posedge clk) begin
        lfsr      <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
        blink_cnt <= blink_cnt + 1'b1;
    end

    // t?c ð?: chu k? m?i bý?c (clock 100 MHz)
    reg [24:0] period;
    always @* begin
        case (lvl)
            2'd0: period = 25'd20_000_000;   // 200 ms
            2'd1: period = 25'd12_000_000;   // 120 ms
            2'd2: period = 25'd8_000_000;    //  80 ms
            default: period = 25'd5_000_000; //  50 ms
        endcase
    end

    // ô ti?p theo c?a ð?u r?n
    wire [5:0] nx_raw = (mdir == 2'd1) ? hx + 6'd1 : (mdir == 2'd3) ? hx - 6'd1 : hx;
    wire [4:0] ny_raw = (mdir == 2'd2) ? hy + 5'd1 : (mdir == 2'd0) ? hy - 5'd1 : hy;
    wire       out_x  = (nx_raw == 6'd0) || (nx_raw == 6'd39);
    wire       out_y  = (ny_raw == 5'd1) || (ny_raw == 5'd29);
    wire       hit_wall = ~wrap_en & (out_x | out_y);
    wire [5:0] nx = !wrap_en ? nx_raw : (nx_raw == 6'd0) ? 6'd38 : (nx_raw == 6'd39) ? 6'd1 : nx_raw;
    wire [4:0] ny = !wrap_en ? ny_raw : (ny_raw == 5'd1) ? 5'd28 : (ny_raw == 5'd29) ? 5'd2 : ny_raw;
    wire [10:0] new_cell = {ny, nx};

    //------------------------------------------------------------------
    // RAM: b?n ð? chi?m ô (2 b?n: logic ð?c / video ð?c) + hàng ð?i ðuôi
    //------------------------------------------------------------------
    reg         g_we, q_we;
    reg  [10:0] g_waddr, q_wdata;
    reg  [9:0]  q_waddr;
    reg         g_wdata;
    wire        g_rdata, v_rdata;
    wire [10:0] q_rdata;
    wire [10:0] g_raddr = (state == ST_FOOD_B || state == ST_FOOD_C) ? {cand_y, cand_x} : new_cell;

    always @* begin
        g_we = 1'b0; g_waddr = 11'd0; g_wdata = 1'b0;
        q_we = 1'b0; q_waddr = 10'd0; q_wdata = 11'd0;
        case (state)
            ST_INIT_CLR:  begin g_we = 1'b1; g_waddr = clr_cnt; g_wdata = 1'b0; end
            ST_INIT_BODY: begin
                g_we = 1'b1; g_waddr = {5'd15, 6'd18 + {4'b0, body_k}}; g_wdata = 1'b1;
                q_we = 1'b1; q_waddr = {8'd0, body_k}; q_wdata = {5'd15, 6'd18 + {4'b0, body_k}};
            end
            ST_CLR_TAIL:  if (!eat_r) begin g_we = 1'b1; g_waddr = q_rdata; g_wdata = 1'b0; end
            ST_SET_HEAD:  begin
                g_we = 1'b1; g_waddr = new_cell; g_wdata = 1'b1;
                q_we = 1'b1; q_waddr = head_ptr; q_wdata = new_cell;
            end
            default: ;
        endcase
    end

    // video ð?c theo ô ðang quét
    reg [9:0] hc = 0, vc = 0;
    wire [5:0] cx = hc[9:4];
    wire [4:0] cy = vc[8:4];

    sdp_ram #(.AW(11), .DW(1))  grid_g (.clk(clk), .we(g_we), .waddr(g_waddr), .wdata(g_wdata),
                                        .raddr(g_raddr), .rdata(g_rdata));
    sdp_ram #(.AW(11), .DW(1))  grid_v (.clk(clk), .we(g_we), .waddr(g_waddr), .wdata(g_wdata),
                                        .raddr({cy, cx}), .rdata(v_rdata));
    sdp_ram #(.AW(10), .DW(11)) tailq  (.clk(clk), .we(q_we), .waddr(q_waddr), .wdata(q_wdata),
                                        .raddr(tail_ptr), .rdata(q_rdata));

    //------------------------------------------------------------------
    // FSM game
    //------------------------------------------------------------------
    wire        eat      = (nx == fx) && (ny == fy);
    wire        body_hit = g_rdata && !((new_cell == q_rdata) && !eat);
    wire        cand_ok  = (cand_x >= 6'd1) && (cand_x <= 6'd38) && (cand_y >= 5'd2) && (cand_y <= 5'd28);
    wire [11:0] score_bcd = {sh, st, so};
    wire [11:0] best_bcd  = {bh, bt, bo};

    always @(posedge clk) begin
        if (rst) begin
            state <= ST_INIT_CLR; clr_cnt <= 0; body_k <= 0;
            dir <= 2'd1; mdir <= 2'd1;
            sh <= 0; st <= 0; so <= 0; bh <= 0; bt <= 0; bo <= 0;
            tick_cnt <= 0; lock <= 0; eat_r <= 0; idle_after_food <= 1;
            head_ptr <= 0; tail_ptr <= 0; hx <= 6'd20; hy <= 5'd15; fx <= 0; fy <= 0;
            cand_x <= 0; cand_y <= 0;
        end else begin
            // ð?i hý?ng (không cho quay ð?u 180 ð? so v?i hý?ng v?a ði)
            if (btn_rise[1] && mdir != 2'd2) dir <= 2'd0;   // lên
            if (btn_rise[3] && mdir != 2'd3) dir <= 2'd1;   // ph?i
            if (btn_rise[2] && mdir != 2'd0) dir <= 2'd2;   // xu?ng
            if (btn_rise[0] && mdir != 2'd1) dir <= 2'd3;   // trái

            case (state)
                //---------------- kh?i t?o ván m?i ----------------
                ST_INIT_CLR: begin
                    if (clr_cnt == 11'd2047) begin state <= ST_INIT_BODY; body_k <= 0; end
                    clr_cnt <= clr_cnt + 1'b1;
                end
                ST_INIT_BODY: begin
                    if (body_k == 2'd2) begin
                        head_ptr <= 10'd3; tail_ptr <= 10'd0;
                        hx <= 6'd20; hy <= 5'd15;
                        dir <= 2'd1; mdir <= 2'd1;
                        sh <= 0; st <= 0; so <= 0;
                        idle_after_food <= 1'b1;
                        state <= ST_FOOD_A;
                    end else
                        body_k <= body_k + 1'b1;
                end
                //---------------- sinh m?i ng?u nhiên ----------------
                ST_FOOD_A: begin
                    cand_x <= lfsr[5:0];
                    cand_y <= lfsr[10:6];
                    state  <= ST_FOOD_B;
                end
                ST_FOOD_B: state <= ST_FOOD_C;
                ST_FOOD_C: begin
                    if (cand_ok && !g_rdata) begin
                        fx <= cand_x; fy <= cand_y;
                        tick_cnt <= 0;
                        state <= idle_after_food ? ST_IDLE_WAIT : ST_WAIT;
                    end else
                        state <= ST_FOOD_A;
                end
                //---------------- ch? b?t ð?u ----------------
                ST_IDLE_WAIT: begin
                    if (|btn_rise) begin
                        idle_after_food <= 1'b0;
                        tick_cnt <= 0;
                        state <= ST_WAIT;
                    end
                end
                //---------------- ch? tick (pause t?i ðây) ----------------
                ST_WAIT: begin
                    if (!pause) begin
                        if (tick_cnt >= period) begin
                            tick_cnt <= 0;
                            mdir  <= dir;
                            state <= ST_READ;
                        end else
                            tick_cnt <= tick_cnt + 1'b1;
                    end
                end
                //---------------- m?t bý?c di chuy?n ----------------
                ST_READ: state <= ST_CHK;
                ST_CHK: begin
                    if (hit_wall || body_hit) begin
                        state <= ST_OVER;
                        lock  <= 0;
                        if (score_bcd > best_bcd) {bh, bt, bo} <= score_bcd;
                    end else begin
                        eat_r <= eat;
                        state <= ST_CLR_TAIL;
                    end
                end
                ST_CLR_TAIL: begin
                    if (!eat_r) tail_ptr <= tail_ptr + 1'b1;
                    state <= ST_SET_HEAD;
                end
                ST_SET_HEAD: begin
                    head_ptr <= head_ptr + 1'b1;
                    hx <= nx; hy <= ny;
                    if (eat_r) begin
                        // tãng ði?m BCD (b?o h?a ? 999)
                        if (so != 4'd9) so <= so + 1'b1;
                        else begin
                            so <= 4'd0;
                            if (st != 4'd9) st <= st + 1'b1;
                            else begin
                                st <= 4'd0;
                                if (sh != 4'd9) sh <= sh + 1'b1;
                                else begin so <= 4'd9; st <= 4'd9; end
                            end
                        end
                        state <= ST_FOOD_A;
                    end else
                        state <= ST_WAIT;
                end
                //---------------- thua ----------------
                ST_OVER: begin
                    if (lock != 27'd100_000_000) lock <= lock + 1'b1;   // khóa 1 s
                    else if (|btn_rise) begin
                        state <= ST_INIT_CLR;
                        clr_cnt <= 0;
                    end
                end
                default: state <= ST_INIT_CLR;
            endcase
        end
    end

    assign led = (state == ST_OVER) ? {4{blink_cnt[24]}} : so;

    //------------------------------------------------------------------
    // VGA: xung cho phép pixel 25 MHz + b? ð?m quét
    //------------------------------------------------------------------
    reg [1:0] pix_cnt = 0;
    always @(posedge clk) pix_cnt <= pix_cnt + 1'b1;
    wire pix_ce = (pix_cnt == 2'd3);

    wire active = (hc < 10'd640) && (vc < 10'd480);
    wire [3:0] px = hc[3:0];
    wire [3:0] py = vc[3:0];

    //------------------------------------------------------------------
    // Font 5x7
    //------------------------------------------------------------------
    function [34:0] font;
        input [5:0] c;
        begin
            case (c)
                C_A: font = 35'b01110_10001_10001_11111_10001_10001_10001;
                C_B: font = 35'b11110_10001_10001_11110_10001_10001_11110;
                C_C: font = 35'b01110_10001_10000_10000_10000_10001_01110;
                C_E: font = 35'b11111_10000_10000_11110_10000_10000_11111;
                C_G: font = 35'b01110_10001_10000_10111_10001_10001_01111;
                C_K: font = 35'b10001_10010_10100_11000_10100_10010_10001;
                C_L: font = 35'b10000_10000_10000_10000_10000_10000_11111;
                C_M: font = 35'b10001_11011_10101_10101_10001_10001_10001;
                C_N: font = 35'b10001_11001_10101_10011_10001_10001_10001;
                C_O: font = 35'b01110_10001_10001_10001_10001_10001_01110;
                C_P: font = 35'b11110_10001_10001_11110_10000_10000_10000;
                C_R: font = 35'b11110_10001_10001_11110_10100_10010_10001;
                C_S: font = 35'b01111_10000_10000_01110_00001_00001_11110;
                C_T: font = 35'b11111_00100_00100_00100_00100_00100_00100;
                C_U: font = 35'b10001_10001_10001_10001_10001_10001_01110;
                C_V: font = 35'b10001_10001_10001_10001_10001_01010_00100;
                C_W: font = 35'b10001_10001_10001_10101_10101_11011_10001;
                C_Y: font = 35'b10001_10001_01010_00100_00100_00100_00100;
                6'd32: font = 35'b01110_10001_10011_10101_11001_10001_01110; // 0
                6'd33: font = 35'b00100_01100_00100_00100_00100_00100_01110; // 1
                6'd34: font = 35'b01110_10001_00001_00010_00100_01000_11111; // 2
                6'd35: font = 35'b11110_00001_00001_01110_00001_00001_11110; // 3
                6'd36: font = 35'b00010_00110_01010_10010_11111_00010_00010; // 4
                6'd37: font = 35'b11111_10000_11110_00001_00001_10001_01110; // 5
                6'd38: font = 35'b00110_01000_10000_11110_10001_10001_01110; // 6
                6'd39: font = 35'b11111_00001_00010_00100_01000_01000_01000; // 7
                6'd40: font = 35'b01110_10001_10001_01110_10001_10001_01110; // 8
                6'd41: font = 35'b01110_10001_10001_01111_00001_00010_01100; // 9
                default: font = 35'd0;
            endcase
        end
    endfunction

    //------------------------------------------------------------------
    // B? c?c ch? theo ô 16x16
    //------------------------------------------------------------------
    wire is_idle    = (state == ST_IDLE_WAIT);
    wire is_over    = (state == ST_OVER);
    wire show_pause = pause && (state == ST_WAIT);

    reg [5:0] ch_c;
    always @* begin
        ch_c = C_NONE;
        if (cy == 5'd0) begin
            case (cx)
                6'd1:  ch_c = C_S;  6'd2:  ch_c = C_C;  6'd3: ch_c = C_O;
                6'd4:  ch_c = C_R;  6'd5:  ch_c = C_E;
                6'd7:  ch_c = {2'b10, sh};  6'd8:  ch_c = {2'b10, st};  6'd9:  ch_c = {2'b10, so};
                6'd13: ch_c = C_B;  6'd14: ch_c = C_E;  6'd15: ch_c = C_S;  6'd16: ch_c = C_T;
                6'd18: ch_c = {2'b10, bh};  6'd19: ch_c = {2'b10, bt};  6'd20: ch_c = {2'b10, bo};
                6'd25: ch_c = C_W;
                6'd26: ch_c = wrap_en ? C_R : C_A;
                6'd27: ch_c = wrap_en ? C_A : C_L;
                6'd28: ch_c = wrap_en ? C_P : C_L;
                6'd31: ch_c = C_L;  6'd32: ch_c = C_V;
                6'd34: ch_c = 6'd33 + {4'b0, lvl};
                default: ch_c = C_NONE;
            endcase
        end else if (is_idle) begin
            if (cy >= 5'd9 && cy <= 5'd15 && cx >= 6'd11 && cx <= 6'd28) ch_c = C_SP;
            if (cy == 5'd11 && cx >= 6'd17 && cx <= 6'd21) begin
                case (cx - 6'd17)
                    0: ch_c = C_S; 1: ch_c = C_N; 2: ch_c = C_A; 3: ch_c = C_K; 4: ch_c = C_E;
                    default: ;
                endcase
            end
            if (cy == 5'd13 && cx >= 6'd12 && cx <= 6'd27) begin   // PRESS ANY BUTTON
                case (cx - 6'd12)
                    0: ch_c = C_P; 1: ch_c = C_R; 2: ch_c = C_E; 3: ch_c = C_S; 4: ch_c = C_S;
                    5: ch_c = C_SP; 6: ch_c = C_A; 7: ch_c = C_N; 8: ch_c = C_Y; 9: ch_c = C_SP;
                    10: ch_c = C_B; 11: ch_c = C_U; 12: ch_c = C_T; 13: ch_c = C_T;
                    14: ch_c = C_O; 15: ch_c = C_N;
                    default: ;
                endcase
            end
        end else if (is_over) begin
            if (cy >= 5'd11 && cy <= 5'd15 && cx >= 6'd13 && cx <= 6'd26) ch_c = C_SP;
            if (cy == 5'd12 && cx >= 6'd15 && cx <= 6'd23) begin   // GAME OVER
                case (cx - 6'd15)
                    0: ch_c = C_G; 1: ch_c = C_A; 2: ch_c = C_M; 3: ch_c = C_E; 4: ch_c = C_SP;
                    5: ch_c = C_O; 6: ch_c = C_V; 7: ch_c = C_E; 8: ch_c = C_R;
                    default: ;
                endcase
            end
            if (cy == 5'd14) begin
                case (cx)
                    6'd15: ch_c = C_S; 6'd16: ch_c = C_C; 6'd17: ch_c = C_O;
                    6'd18: ch_c = C_R; 6'd19: ch_c = C_E;
                    6'd21: ch_c = {2'b10, sh}; 6'd22: ch_c = {2'b10, st}; 6'd23: ch_c = {2'b10, so};
                    default: ;
                endcase
            end
        end else if (show_pause) begin
            if (cy == 5'd14 && cx >= 6'd16 && cx <= 6'd22) ch_c = C_SP;
            if (cy == 5'd14 && cx >= 6'd17 && cx <= 6'd21) begin   // PAUSE
                case (cx - 6'd17)
                    0: ch_c = C_P; 1: ch_c = C_A; 2: ch_c = C_U; 3: ch_c = C_S; 4: ch_c = C_E;
                    default: ;
                endcase
            end
        end
    end

    //------------------------------------------------------------------
    // Pipeline hi?n th? (m?i pixel gi? 4 clock nên có th?i gian ðãng k?)
    //------------------------------------------------------------------
    reg [5:0]  char_q;
    reg        head_q, food_q;
    reg [34:0] glyph_q;
    always @(posedge clk) begin
        char_q  <= ch_c;
        head_q  <= (cx == hx) && (cy == hy);
        food_q  <= (cx == fx) && (cy == fy);
        glyph_q <= font(char_q);
    end

    wire [3:0] gxx = px - 4'd3;
    wire [3:0] gyy = py - 4'd1;
    wire [2:0] gx  = gxx[3:1];
    wire [2:0] gy  = gyy[3:1];
    wire       in_glyph = (px >= 4'd3) && (px <= 4'd12) && (py >= 4'd1) && (py <= 4'd14);
    wire [5:0] gidx = 6'd34 - ({3'b0, gy} * 6'd5) - {3'b0, gx};
    wire       glyph_on = in_glyph && glyph_q[gidx];

    wire is_wall = (cy >= 5'd1) && ((cy == 5'd1) || (cy == 5'd29) || (cx == 6'd0) || (cx == 6'd39));
    wire wall_edge = (px == 4'd0) || (px == 4'd15) || (py == 4'd0) || (py == 4'd15);

    reg [11:0] rgb;
    always @* begin
        rgb = (cx[0] ^ cy[0]) ? 12'h010 : 12'h020;           // n?n caro xanh t?i
        if (cy == 5'd0) rgb = 12'h113;                        // thanh HUD
        if (char_q != C_NONE) begin
            rgb = (cy == 5'd0) ? 12'h113 : 12'h006;
            if (glyph_on) rgb = (cy == 5'd0) ? 12'hFFF : 12'hFE0;
        end else if (is_wall) begin
            if (wrap_en) rgb = wall_edge ? 12'h034 : 12'h068;
            else         rgb = wall_edge ? 12'h620 : 12'hA40;
        end else if (head_q) begin
            rgb = is_over ? 12'hF44 : 12'h8F8;
        end else if (v_rdata) begin
            if (px >= 4'd1 && px <= 4'd14 && py >= 4'd1 && py <= 4'd14)
                rgb = is_over ? 12'hA00 : 12'h0C0;
        end else if (food_q) begin
            if (px >= 4'd3 && px <= 4'd12 && py >= 4'd3 && py <= 4'd12)
                rgb = 12'hF22;
        end
    end

    always @(posedge clk) begin
        if (pix_ce) begin
            vga_r  <= active ? rgb[11:8] : 4'h0;
            vga_g  <= active ? rgb[7:4]  : 4'h0;
            vga_b  <= active ? rgb[3:0]  : 4'h0;
            vga_hs <= ~((hc >= 10'd656) && (hc < 10'd752));
            vga_vs <= ~((vc >= 10'd490) && (vc < 10'd492));
            if (hc == 10'd799) begin
                hc <= 10'd0;
                vc <= (vc == 10'd524) ? 10'd0 : vc + 1'b1;
            end else
                hc <= hc + 1'b1;
        end
    end
endmodule