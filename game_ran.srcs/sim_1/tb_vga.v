`timescale 1ns / 1ps

module tb_snake_move;
    reg clk = 0;
    reg rst_n = 0;
    reg [3:0] btn = 0;
    reg [3:0] sw  = 0;                
    wire [3:0] vga_r, vga_g, vga_b, led;
    wire vga_hs, vga_vs;
    integer errors = 0;

    snake_top dut (.clk(clk), .rst_n(rst_n), .btn(btn), .sw(sw),
        .vga_r(vga_r), .vga_g(vga_g), .vga_b(vga_b),
        .vga_hs(vga_hs), .vga_vs(vga_vs), .led(led));

    always #5 clk = ~clk;               // 100 MHz

   
    defparam dut.g_db[0].u_b.CNT_MAX = 4;
    defparam dut.g_db[1].u_b.CNT_MAX = 4;
    defparam dut.g_db[2].u_b.CNT_MAX = 4;
    defparam dut.g_db[3].u_b.CNT_MAX = 4;


    wire [3:0] state  = dut.state;
    wire [5:0] hx     = dut.hx;
    wire [4:0] hy     = dut.hy;
    wire [9:0] length = dut.head_ptr - dut.tail_ptr;

    localparam ST_IDLE_WAIT = 5, ST_WAIT = 6, ST_SET_HEAD = 10, ST_OVER = 11;
    localparam LEFT = 0, UP = 1, DOWN = 2, RIGHT = 3;

    task press(input integer i);
        begin
            @(negedge clk) btn[i] = 1;
            repeat (20) @(negedge clk);
            btn[i] = 0;
            repeat (20) @(negedge clk);
        end
    endtask

    task step;                   
        begin
            wait (dut.state == ST_SET_HEAD);
            wait (dut.state != ST_SET_HEAD);
            #1;
        end
    endtask

    task check(input integer x, input integer y, input [8*24-1:0] name);
        begin
            if (hx !== x || hy !== y) begin
                errors = errors + 1;
                $display("SAI  %0s: dau=(%0d,%0d), mong doi (%0d,%0d)", name, hx, hy, x, y);
            end else
                $display("DUNG %0s: dau=(%0d,%0d), dai=%0d", name, hx, hy, length);
        end
    endtask

    task place_food(input integer x, input integer y);
        begin
            dut.fx = x;
            dut.fy = y;
        end
    endtask

    integer len0;

    initial begin
        force dut.period = 25'd200;     
        dut.blink_cnt = 0;
        #200 rst_n = 1;

        wait (dut.state == ST_IDLE_WAIT);
        #1 check(20, 15, "Khoi tao");
        place_food(1, 2);      

        press(RIGHT);  step;  check(21, 15, "Di sang phai");
        press(UP);     step;  check(21, 14, "Re len");
        press(LEFT);   step;  check(20, 14, "Re trai");
        press(RIGHT);  step;  check(19, 14, "Chong quay dau 180");
        press(DOWN);   step;  check(19, 15, "Re xuong");

        len0 = length;
        place_food(19, 16);
        step;  check(19, 16, "An moi");
        if (length !== len0 + 1 || dut.so !== 4'd1) begin
            errors = errors + 1;
            $display("SAI  An moi: dai=%0d, diem=%0d", length, dut.so);
        end else
            $display("DUNG Dai them 1, diem = 1");
        wait (dut.state == ST_WAIT);
        place_food(1, 2);

 
        wait (dut.state == ST_OVER);
        #1 check(19, 28, "Dam tuong (WALL)");

        $display("Ket thuc: errors = %0d", errors);
        #2000 $finish;
    end

    initial begin                       // ch?n treo m� ph?ng
        #1_000_000 $display("TIMEOUT");
        $finish;
    end
endmodule
