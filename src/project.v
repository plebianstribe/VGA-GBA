/*
 * Tiny Yellow Walk - compact procedural VGA world.
 * VGA interface based on the Tiny Tapeout VGA example
 * Copyright (c) 2024 Renaldas Zioma, based on examples by Uri Shaked.
 * SPDX-License-Identifier: Apache-2.0
 * ui_in: 0 left, 1 right, 2 up, 3 down, 7 home (active high).
 */
`default_nettype none
module tt_um_vga_example (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire ena, clk, rst_n
);
    wire hsync, vsync, video_active;
    wire [9:0] pix_x, pix_y;
    hvsync_generator hvsync_gen (
        .clk(clk), .reset(~rst_n), .hsync(hsync), .vsync(vsync),
        .display_on(video_active), .hpos(pix_x), .vpos(pix_y)
    );
    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;
    wire _unused_ok = &{1'b0, ena, uio_in, ui_in[6:4],
                         pix_x[1:0], pix_y[1:0], shifted_sprite[31:2]};
    
    // Move one logical pixel every two frames, in one direction only.
    reg [15:0] cam_x, cam_y;
    reg vs_d, pace, walking;
    reg [1:0] face; // 0 down, 1 up, 2 left, 3 right
    wire up = ui_in[2] & ~ui_in[3];
    wire dn = ui_in[3] & ~ui_in[2];
    wire lf = ui_in[0] & ~ui_in[1];
    wire rt = ui_in[1] & ~ui_in[0];
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cam_x <= 0; cam_y <= 0;
            vs_d <= 0; pace <= 0; walking <= 0; face <= 0;
        end else begin
            vs_d <= vsync;
            if (vsync && !vs_d) begin
                if (ui_in[7]) begin
                    cam_x <= 0; cam_y <= 0;
                    pace <= 0; walking <= 0; face <= 0;
                end else begin
                    pace <= ~pace;
                    walking <= up | dn | lf | rt;
                    if (up || dn) begin
                        face <= up ? 2'd1 : 2'd0;
                        if (pace) cam_y <= cam_y + (up ? 16'hffff : 16'h0001);
                    end else if (lf || rt) begin
                        face <= lf ? 2'd2 : 2'd3;
                        if (pace) cam_x <= cam_x + (lf ? 16'hffff : 16'h0001);
                    end
                end
            end
        end
    end

    // 160x120 logical pixels, scaled 4x; 16x16 logical world tiles.
    wire [7:0] sx = pix_x[9:2], sy = pix_y[9:2];
    wire [15:0] wx = cam_x + {8'b0, sx};
    wire [15:0] wy = cam_y + {8'b0, sy};
    wire [11:0] tx = wx[15:4], ty = wy[15:4];
    wire [2:0] x = wx[3:1], y = wy[3:1];

    // Cheap deterministic coordinate hash; no RAM or random state.
    wire [2:0] a = tx[2:0] ^ tx[5:3] ^ tx[8:6] ^ tx[11:9];
    wire [2:0] b = ty[2:0] ^ ty[5:3] ^ ty[8:6] ^ ty[11:9];
    wire [2:0] hash = a ^ {b[0],b[2:1]} ^
                      {a[1]&b[2],a[0]&b[1],a[2]&b[0]};
    localparam [2:0] GRASS=0, PATH=1, TREE=4, ROCK=5,
                     FLOWER=6, POND=7, HOUSE=2, SIGN=3;
    wire home = (wx < 16'd160) && (wy < 16'd120);
    reg [2:0] kind;
    always @* begin
        // Open fields are more common than objects.
        kind = hash[2] ? hash : GRASS;
        if (home) begin
            kind = GRASS;
            if ((tx[3:0]==4 && wx[3]) || (tx[3:0]==5 && !wx[3]) ||
                (ty[2:0]==3 && wy[3]) || (ty[2:0]==4 && !wy[3]))
                kind = PATH;
            if (ty[2:0]==0 && tx[0]) kind = TREE;
            if (tx[3:0]==2 && ty[2:0]==1) kind = HOUSE;
            if (tx[3:0]==7 && ty[2:0]==5) kind = POND;
            if (tx[3:0]==6 && ty[2:0]==2) kind = SIGN;
        end
    end

    // Use only two bits per internal shade; decode RGB at the output.
    localparam [1:0] LIGHT=0, FIELD=1, OLIVE=2, DARK=3;
    wire mid_x = (x>=2 && x<=5);
    wire wide_x = (x>=1 && x<=6);
    reg [1:0] terrain;
    always @* begin
        terrain = FIELD;
        case (kind)
            PATH: terrain = LIGHT;
            TREE: begin
                if (wide_x && y>=1 && y<=5)
                    terrain = (mid_x && y>=2 && y<=4) ? OLIVE : DARK;
                else if (mid_x && y==0) terrain = DARK;
                else if (mid_x && y==6) terrain = DARK;
            end
            ROCK: begin
                if (mid_x && y==3) terrain = OLIVE;
                if (wide_x && y>=4 && y<=5) terrain = (y==4) ? OLIVE : DARK;
            end
            FLOWER: begin
                if ((x==2 && y==2) || (x==5 && y==5)) terrain = DARK;
                if ((x==2 && y==3) || (x==5 && y==6)) terrain = OLIVE;
            end
            POND: begin
                if (wide_x && y>=1 && y<=6) begin
                    terrain = OLIVE;
                    if ((y==2 || y==5) && mid_x && x[0]) terrain = LIGHT;
                end
            end
            HOUSE: begin
                if ((y==0 && mid_x) || (y==1 && wide_x) || y==2)
                    terrain = DARK;
                else if (wide_x && y>=3 && y<=6) begin
                    terrain = LIGHT;
                    if ((y==4 && (x==2 || x==5)) ||
                        ((y==5 || y==6) && mid_x)) terrain = DARK;
                end
            end
            SIGN: begin
                if (mid_x && y>=2 && y<=3) terrain = DARK;
                if (x==3 && y>=4 && y<=5) terrain = OLIVE;
            end
            default: begin
                if ((x==2 && y==3) || (x==6 && y==6)) terrain = OLIVE;
            end
        endcase
    end

    // Centered 8x8 art sprite, each art pixel 8 VGA pixels wide.
    // Bounds: x=288..351, y=208..271, independent of camera.
    wire player = (sx>=72 && sx<88 && sy>=52 && sy<68);
    wire [2:0] px = sx[3:1] ^ 3'b100;
    wire [2:0] py = sy[3:1] - 3'd2;
    wire body = (px>=2 && px<=5);
    wire arms = (px>=1 && px<=6);
    wire stride = walking && (cam_x[2] ^ cam_y[2]);
    reg [1:0] shade;
    always @* begin
        shade = terrain;
        if (player) begin
            case (py)
                0: if (body) shade = DARK;
                1: if (arms) shade = OLIVE;
                2: if (body) shade = (face==1) ? DARK : LIGHT;
                3: if (body) begin
                    shade = (face==1) ? DARK : LIGHT;
                    if ((face==0 && (px==2 || px==5)) ||
                        (face==2 && px==2) || (face==3 && px==5)) shade = DARK;
                end
                4: if (arms) shade = body ? OLIVE : LIGHT;
                5: if (body) shade = DARK;
                6: if (px==2 || px==5) shade = DARK;
                7: if (walking && ((stride && px==2) || (!stride && px==5)))
                       shade = DARK;
            endcase
        end
    end
    wire [5:0] rgb = !video_active ? 6'b0 :
        (shade==LIGHT) ? 6'b11_11_10 :
        (shade==FIELD) ? 6'b11_11_01 :
        (shade==OLIVE) ? 6'b01_10_00 : 6'b00_01_00;
    wire [1:0] R = rgb[5:4], G = rgb[3:2], B = rgb[1:0];
    assign uo_out = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
endmodule
`default_nettype wire
