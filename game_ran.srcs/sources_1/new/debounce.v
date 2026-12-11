module debounce #(parameter integer CNT_MAX = 1_000_000) (  // 10 ms @100MHz
    input  wire clk,
    input  wire rst,
    input  wire din,
    output reg  q,
    output wire rise
);
    reg s0, s1, q_d;
    reg [19:0] cnt;

    always @(posedge clk) begin
        s0 <= din;
        s1 <= s0;
        q_d <= q;
        if (rst) begin
            cnt <= 0;
            q   <= 1'b0;
        end else if (s1 != q) begin
            if (cnt == CNT_MAX) begin
                q   <= s1;
                cnt <= 0;
            end else
                cnt <= cnt + 1'b1;
        end else
            cnt <= 0;
    end

    assign rise = q & ~q_d;
endmodule