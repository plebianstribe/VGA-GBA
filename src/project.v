/*
 * Endless Yellow Walk - original procedural pixel-art VGA demo.
 * Top-level interface based on the Tiny Tapeout VGA example.
 * VGA example: Copyright (c) 2024 Renaldas Zioma,
 * based on the VGA examples by Uri Shaked.
 * Reference: https://github.com/zvea/tiny-breakout
 * Developed with AI assistance from OpenAI ChatGPT.
 * SPDX-License-Identifier: Apache-2.0
 *
 * Playground: https://vga-playground.com/
 * Replace project.v only. Keep hvsync_generator.v.
 * Direct: ui[0]=left, [1]=right, [2]=up, [3]=down, [4]=collision enable, [7]=home.
 * ui[4] high: trees solid; low: free movement. Active-high, synchronized.
 * Indexed colour retro edition with tree collision and arm swing.
 * 16-entry palette, native RGB222 (six VGA colour pins, 64 possible colours).
 * Keep 2-bit sprite art and 2-bit landmark codes; expand colour late.
 * Split sprite pixel mux across existing stages to reduce register width.
 * 12-bit modular world (4096x4096 logical pixels), original 16x16 artwork,
 * original home map and four-stage pixel pipeline. GF180 area/timing unverified.
 * Collision reuses the renderer in vertical blanking; no second terrain decoder.
 *
 * 640x480 VGA, 160x120 logical pixels, 4x integer scaling.
 * No framebuffer, CPU, external RAM, division or multiplication.
 */
`default_nettype none

module tt_um_gba_yellow (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    wire hsync, vsync, video_active;
    wire [9:0] pix_x, pix_y;
    wire [1:0] R, G, B;

    hvsync_generator hvsync_gen (
        .clk(clk), .reset(~rst_n),
        .hsync(hsync), .vsync(vsync),
        .display_on(video_active), .hpos(pix_x), .vpos(pix_y)
    );
    // Delay sync and blanking by exactly the same four clocks as RGB.
    reg [3:0] hs_pipe, vs_pipe, active_pipe;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hs_pipe <= 4'b0;
            vs_pipe <= 4'b0;
            active_pipe <= 4'b0;
        end else begin
            hs_pipe <= {hs_pipe[2:0], hsync};
            vs_pipe <= {vs_pipe[2:0], vsync};
            active_pipe <= {active_pipe[2:0], video_active};
        end
    end
    assign uo_out = {hs_pipe[3], B[0], G[0], R[0], vs_pipe[3], B[1], G[1], R[1]};
    assign uio_out = 8'b0;
    assign uio_oe = 8'b0;

    // Direct active-high inputs, synchronized to the pixel clock.
    reg [5:0] buttons_meta, buttons;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            buttons_meta <= 6'b0;
            buttons <= 6'b0;
        end else begin
            buttons_meta <= {ui_in[7], ui_in[4:0]};
            buttons <= buttons_meta;
        end
    end
    wire btn_left  = buttons[0];
    wire btn_right = buttons[1];
    wire btn_up    = buttons[2];
    wire btn_down  = buttons[3];
    wire btn_collision = buttons[4];
    wire btn_home  = buttons[5];

    // Cancel opposing directions. Vertical wins if both axes are pressed.
    localparam [1:0] DOWN=2'd0, UP=2'd1, LEFT=2'd2, RIGHT=2'd3;
    reg [1:0] requested_dir;
    reg requested_move;
    always @* begin
        requested_dir = DOWN;
        requested_move = 1'b1;
        if (btn_up && !btn_down) requested_dir = UP;
        else if (btn_down && !btn_up) requested_dir = DOWN;
        else if (btn_left && !btn_right) requested_dir = LEFT;
        else if (btn_right && !btn_left) requested_dir = RIGHT;
        else requested_move = 1'b0;
    end

    // Camera top-left in world space. Modular arithmetic allows travel
    // across zero in either direction without a seam in the tile grid.
    reg [11:0] camera_x, camera_y;
    reg [1:0] facing;
    reg walking;
    reg [3:0] walk_phase;
    // Reuse the existing sync pipeline to schedule two collision samples.
    // At the rising VSYNC edge latch the input; the next two clocks probe
    // the leading foot corners, and the fourth clock commits movement.
    wire frame_tick = vsync & ~vs_pipe[0];
    wire collision_probe = vs_pipe[0] & ~vs_pipe[2];
    wire collision_second = vs_pipe[1];
    wire movement_tick = vs_pipe[2] & ~vs_pipe[3];
    wire tree_blocked;
    wire [11:0] stepped_camera;

    function [11:0] camera_step;
        input [11:0] p;
        input minus;
        reg [11:0] q;
        begin
            q = p;
            q[3:0] = p[3:0] + {{3{minus}}, 1'b1};
            if (minus ? (p[3:0] == 4'd0) : (&p[3:0]))
                q[7:4] = p[7:4] + {{3{minus}}, 1'b1};
            if (minus ? (p[7:0] == 8'd0) : (&p[7:0]))
                q[11:8] = p[11:8] + {{3{minus}}, 1'b1};
            camera_step = q;
        end
    endfunction

    // Share one increment/decrement network across the two camera axes.
    assign stepped_camera = camera_step(facing[1] ? camera_x : camera_y,
                                        facing[1] ^ facing[0]);

    // All state uses the pixel clock. Update once per frame in blanking.
    // One logical pixel/frame = 4 VGA pixels/frame at nominal 60 Hz.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            camera_x <= 12'd0;
            camera_y <= 12'd0;
            facing <= DOWN;
            walking <= 1'b0;
            walk_phase <= 4'd0;
        end else begin
            if (frame_tick) begin
                if (btn_home) begin
                    camera_x <= 12'd0;
                    camera_y <= 12'd0;
                    facing <= DOWN;
                    walking <= 1'b0;
                    walk_phase <= 4'd0;
                end else if (requested_move) begin
                    facing <= requested_dir;
                    walking <= 1'b1;
                    walk_phase <= walk_phase + 4'd1;
                end else begin
                    walking <= 1'b0;
                    walk_phase <= 4'd0;
                end
            end else if (movement_tick && walking && !tree_blocked) begin
                // Animation follows held input even when the camera cannot move.
                if (facing[1])
                    camera_x <= stepped_camera;
                else
                    camera_y <= stepped_camera;
            end
        end
    end

    // The low two VGA bits are discarded to make crisp 4x4 pixels.
    wire [7:0] sx = pix_x[9:2];
    wire [7:0] sy = pix_y[9:2];
    // The foot hitbox is x=76..83, y=62..66 (screen logical pixels).
    // Probe the two endpoints of its leading edge, one pixel ahead.
    // Each edge is shorter than a tile; the two samples cover every tile
    // touched, including the half-tile at the home-map bottom boundary.
    // Constants are chosen by the latched direction, not live inputs.
    wire [7:0] probe_x = facing[1] ? (facing[0] ? 8'd84 : 8'd75) :
                                     (collision_second ? 8'd83 : 8'd76);
    wire [7:0] probe_y = facing[1] ? (collision_second ? 8'd66 : 8'd62) :
                                     (facing[0] ? 8'd61 : 8'd67);
    // Stage 1: share the existing coordinate adders, only in blanking.
    reg [11:0] wx, wy;
    always @(posedge clk) begin
        wx <= camera_x + {4'd0, (collision_probe ? probe_x : sx)};
        wy <= camera_y + {4'd0, (collision_probe ? probe_y : sy)};
    end
    wire [7:0] tx = wx[11:4];
    wire [7:0] ty = wy[11:4];

    // Shared material indices. RGB222 conversion occurs only at stage 4.
    // Indices 9..15 are the seven opaque sprite codes with bit 3 set.
    // This encoding eliminates a sprite-to-material lookup at stage 4.
    localparam [3:0] C_GRASS=4'd0, C_GRASS_DARK=4'd1, C_TREE=4'd2,
                     C_LEAF=4'd3, C_SAND=4'd4, C_ROCK=4'd5,
                     C_WATER=4'd6, C_FOAM=4'd7, C_YELLOW=4'd8,
                     C_INK=4'd9, C_BLUE=4'd10, C_CREAM=4'd11,
                     C_RED=4'd12, C_SHADOW=4'd13, C_BARK=4'd14,
                     C_WHITE=4'd15;
    localparam [2:0] T_GRASS=0, T_TUFT=1, T_TREE=2, T_FLOWER=3,
                     T_ROCK=4, T_WATER=5, T_PATH=6, T_FENCE=7;

    // Small combinational coordinate mixer. Fold high tile bits into
    // low bits, then combine axes with nonlinear AND terms. No wide adders.
    wire [3:0] mx = tx[3:0] ^ tx[7:4];
    wire [3:0] my = ty[3:0] ^ ty[7:4];
    wire [3:0] hash = mx ^ {my[1:0], my[3:2]} ^
                      ({mx[2:0], mx[3]} & {my[0], my[3:1]}) ^
                      {tx[6], ty[5], 2'b00};
    // Coarse regional variation: constant over groups of 4x4 tiles.
    wire [2:0] region = tx[4:2] ^ ty[7:5] ^ ty[4:2] ^ {2'b00, tx[7]};
    // Exactly the original 160x120 viewport is hand-authored. The
    // partial tile at the bottom is clipped at y=120, not extended.
    wire home_pixel = (wx[11:8] == 4'd0) && (wy[11:8] == 4'd0) &&
                      (wx[7:0] < 8'd160) && (wy[7:0] < 8'd128);
    reg [2:0] tile;
    // Same 80 home tiles as before. Decode shared row/column groups
    // directly, rather than construct a 30-bit row and mux ten columns.
    // x>=10 is a don't-care: home_pixel excludes those columns.
    wire [2:0] home_tile;
    wire row0 = ty[2:0] == 3'd0;
    wire row12 = (ty[2:0] == 3'd1) || (ty[2:0] == 3'd2);
    wire row3 = ty[2:0] == 3'd3;
    wire row4 = ty[2:0] == 3'd4;
    wire row5 = ty[2:0] == 3'd5;
    wire row6 = ty[2:0] == 3'd6;
    wire row7 = ty[2:0] == 3'd7;
    wire col1 = tx[3:0] == 4'd1;
    wire col2 = !tx[0] && tx[1] && !tx[2];
    wire col78 = (tx[3] && !tx[0]) || (tx[0] && tx[1] && tx[2]);
    wire col45 = tx[2] && !tx[1];
    assign home_tile[0] = (row0 && tx[1]) ||
                          ((row12 || row6) && col78) ||
                          (row4 && !tx[1] && !tx[2]) ||
                          ((row5 || row6) && col1) ||
                          (row6 && col2) || (row7 && tx[1] && !tx[0]);
    assign home_tile[1] = (row0 && (tx[0] || !tx[2]) &&
                                   (tx[2] || !tx[0] || !tx[1])) ||
                          (row12 && !tx[1] && (tx[0] || !tx[2]) &&
                                    (tx[0] || !tx[3]) && (tx[2] || tx[3] || !tx[0])) ||
                          row3 || (row4 && !tx[1] && (tx[2] || !tx[0])) ||
                          (row5 && !tx[1] && (tx[0] || !tx[3])) ||
                          (row6 && (!tx[1] || (!tx[0] && !tx[2]))) ||
                          (row7 && (tx[2] || !tx[0] || !tx[1]));
    assign home_tile[2] = (row12 && ((tx[0] && tx[2]) || (tx[3] && !tx[0]))) ||
                          row3 || ((row4 || row7) && col45) ||
                          ((row5 || row6) && (col1 || col45));
    always @* begin
        if (home_pixel) begin
            tile = home_tile;
        end else begin
            // Mostly open meadows, with occasional denser groves/pools.
            case (hash)
                4'd0,4'd1: tile = T_TREE;
                4'd2,4'd3,4'd4: tile = T_TUFT;
                4'd5: tile = T_FLOWER;
                4'd6: tile = T_ROCK;
                4'd7: tile = (region==3'b000) ? T_WATER : T_GRASS;
                4'd8: tile = (region==3'b000) ? T_WATER : T_TUFT;
                4'd9: tile = (region==3'b001) ? T_TREE : T_GRASS;
                default: tile = T_GRASS;
            endcase
        end
    end

    // Stage 2: retain the selected tile and home coordinates.
    reg [2:0] tile_q;
    reg [7:0] home_wx, home_wy;
    wire [3:0] lx_q = home_wx[3:0];
    wire [3:0] ly_q = home_wy[3:0];
    reg home_q;
    always @(posedge clk) begin
        tile_q <= tile;
        home_wx <= wx[7:0];
        home_wy <= wy[7:0];
        home_q <= home_pixel;
    end

    // First probe is now in tile_q; second is at the shared decoder output.
    // The camera only consumes this result on movement_tick, in blanking.
    // Only enforce the probe result when the synchronized switch is high.
    // Probes continue in blanking even when disabled: no extra state or mux.
    assign tree_blocked = btn_collision && ((tile_q == T_TREE) || (tile == T_TREE));

    // Tile artwork: retain the original geometry and directly assign compact
    // materials. No secondary grayscale/glint decoder or RGB-wide renderer.
    reg [3:0] scenery;
    always @* begin
        scenery = C_GRASS;
        case (tile_q)
            T_GRASS: begin
                if (((lx_q==3)&&(ly_q==5)) || ((lx_q==12)&&(ly_q==11)))
                    scenery = C_GRASS_DARK;
            end
            T_TUFT: begin
                if (((ly_q==5)&&(lx_q==2 || lx_q==6 || lx_q==10 || lx_q==14)) ||
                    ((ly_q==6)&&(lx_q==3 || lx_q==5 || lx_q==11 || lx_q==13)) ||
                    ((ly_q==7)&&(lx_q==4 || lx_q==12)) ||
                    ((ly_q==11)&&(lx_q==1 || lx_q==5 || lx_q==9 || lx_q==13)) ||
                    ((ly_q==12)&&(lx_q==2 || lx_q==4 || lx_q==10 || lx_q==12)) ||
                    ((ly_q==13)&&(lx_q==3 || lx_q==11))) scenery = C_GRASS_DARK;
            end
            T_TREE: begin
                if (ly_q>=13 && ly_q<=14 && lx_q>=3 && lx_q<=12) scenery = C_GRASS_DARK;
                if (ly_q>=10 && ly_q<=13 && lx_q>=6 && lx_q<=9) begin
                    scenery = C_INK;
                    if (lx_q==7 || lx_q==8) scenery = C_BARK;
                end
                if ((ly_q>=2 && ly_q<=10 && lx_q>=2 && lx_q<=13) ||
                    (ly_q>=1 && ly_q<=11 && lx_q>=4 && lx_q<=11)) begin
                    scenery = C_INK;
                    if ((ly_q>=3 && ly_q<=9 && lx_q>=3 && lx_q<=12) ||
                        (ly_q>=2 && ly_q<=10 && lx_q>=5 && lx_q<=10)) begin
                        scenery = C_TREE;
                        if ((ly_q>=3 && ly_q<=6 && lx_q>=4 && lx_q<=10) ||
                            (ly_q==7 && lx_q>=5 && lx_q<=8)) scenery = C_LEAF;
                        if ((ly_q==4 && lx_q>=5 && lx_q<=7) ||
                            (ly_q==5 && lx_q==4)) scenery = C_GRASS;
                        if (ly_q==8 && (lx_q==4 || lx_q==9 || lx_q==11)) scenery = C_INK;
                    end
                end
            end
            T_FLOWER: begin
                if ((lx_q==4 && ly_q>=6 && ly_q<=10) || (lx_q==11 && ly_q>=10 && ly_q<=14))
                    scenery = C_GRASS_DARK;
                if ((lx_q>=3 && lx_q<=5 && ly_q>=3 && ly_q<=5) ||
                    (lx_q>=10 && lx_q<=12 && ly_q>=7 && ly_q<=9)) scenery = C_RED;
                if ((lx_q==4 && ly_q==4) || (lx_q==11 && ly_q==8)) scenery = C_YELLOW;
                if ((lx_q==3 && ly_q==8) || (lx_q==12 && ly_q==12)) scenery = C_GRASS_DARK;
            end
            T_ROCK: begin
                if ((lx_q>=3 && lx_q<=12 && ly_q>=7 && ly_q<=12) ||
                    (lx_q>=5 && lx_q<=10 && ly_q>=5 && ly_q<=13)) begin
                    scenery = C_INK;
                    if (lx_q>=4 && lx_q<=11 && ly_q>=8 && ly_q<=11) scenery = C_ROCK;
                    if (lx_q>=6 && lx_q<=9 && ly_q>=6 && ly_q<=9) scenery = C_WHITE;
                    if (ly_q==11 && lx_q>=8 && lx_q<=11) scenery = C_SHADOW;
                end
            end
            T_WATER: begin
                scenery = C_WATER;
                if ((ly_q==3 && lx_q>=2 && lx_q<=7) || (ly_q==11 && lx_q>=8 && lx_q<=13))
                    scenery = C_FOAM;
                if ((ly_q==4 && lx_q>=5 && lx_q<=9) || (ly_q==12 && lx_q>=11 && lx_q<=14))
                    scenery = C_FOAM;
            end
            T_PATH: begin
                scenery = C_SAND;
                if ((lx_q==2 && ly_q==5) || (lx_q==10 && ly_q==13) ||
                    (lx_q==13 && ly_q==3)) scenery = C_BARK;
            end
            T_FENCE: begin
                if ((ly_q>=5 && ly_q<=6) || (ly_q>=10 && ly_q<=11)) scenery = C_BARK;
                if (lx_q>=6 && lx_q<=9 && ly_q>=3 && ly_q<=13) begin
                    scenery = C_INK;
                    if (lx_q==7 || lx_q==8) scenery = C_SAND;
                end
            end
            default: scenery = C_GRASS;
        endcase
    end

    // Unique home landmarks, clipped to the initial screen in WORLD space.
    // Cottage: gold roof, pale wall, doorway, two dark windows.
    wire [5:0] hx = home_wx[5:0] - 6'd16;
    wire [5:0] hy = home_wy[5:0] - 6'd12;
    wire cottage = home_q && home_wx>= 8'd16 && home_wx< 8'd52 &&
                                   home_wy>= 8'd12 && home_wy< 8'd46;
    wire home_text;
    // Compact landmark code: 00 transparent, 01 black, 10 warm brown,
    // 11 cream. Keeping transparency in the code avoids a third flop.
    localparam [1:0] LM_INK=2'd1, LM_GRAY=2'd2, LM_WHITE=2'd3;
    reg [1:0] landmark;
    always @* begin
        landmark = 2'b00;
        if (cottage) begin
            if (hx>=3 && hx<=32 && hy>=12 && hy<=32) begin
                landmark = LM_WHITE;
                if (hx==3 || hx==32 || hy==32) landmark = LM_INK;
                else if (hy==30 || hy==31) landmark = LM_INK;
                // Door and windows.
                if (hx>=14 && hx<=21 && hy>=21) begin
                    landmark = LM_INK;
                    if (hx>=16 && hx<=19 && hy>=23 && hy<=31) landmark = LM_INK;
                    if (hx==19 && hy==27) landmark = LM_GRAY;
                end
                if (((hx>=6 && hx<=11) || (hx>=24 && hx<=29)) &&
                    hy>=19 && hy<=25) begin
                    landmark = LM_INK;
                    if (hy>=20 && hy<=24 && hx!=8 && hx!=26 && hy!=22)
                        landmark = LM_WHITE;
                end
            end
            // Sloped roof, from the narrow ridge to the wide eaves.
            if (hy<=15 && hx>= (6'd15-hy) && hx<= (6'd20+hy)) begin
                landmark = LM_GRAY;
                if (hy==0 || hy==15 || hx==(6'd15-hy) || hx==(6'd20+hy)) landmark = LM_INK;
                else if (hy[1:0]==2'b11 || (hx[2:0]==3'b0 && hy[1:0]!=0)) landmark = LM_INK;
            end
            // Chimney.
            if (hx>=25 && hx<=29 && hy>=1 && hy<=8) begin
                landmark = LM_INK;
                if (hx>=26 && hx<=28 && hy>=2) landmark = LM_INK;
            end
        end
        // A little front walk joins the house to the main crossroad.
        if (home_q && home_wx>= 8'd30 && home_wx<= 8'd37 && home_wy>= 8'd46 && home_wy< 8'd48)
            landmark = LM_WHITE;
        // The home sign at (98,76) is not generated elsewhere.
        if (home_q && home_wx>= 8'd98 && home_wx<= 8'd125 && home_wy>= 8'd76 && home_wy<= 8'd88) begin
            landmark = LM_GRAY;
            if (home_wx== 8'd98 || home_wx== 8'd125 || home_wy== 8'd76 || home_wy== 8'd88) landmark = LM_INK;
            else if (home_text) landmark = LM_INK;
        end
        if (home_q && (home_wx== 8'd110 || home_wx== 8'd111 || home_wx== 8'd112) &&
            home_wy>= 8'd89 && home_wy<= 8'd93) landmark = LM_INK;
    end

    // Tiny 3x5 bitmap letters H O M E.
    reg [11:0] text_row;
    wire [4:0] sign_x = home_wx[4:0] - 5'd10; // 106 modulo 32 = 10
    wire [4:0] sign_y = home_wy[4:0] - 5'd15; // 79 modulo 32 = 15
    always @* begin
        case (sign_y)
            5'd0: text_row = 12'b101_111_101_111;
            5'd1: text_row = 12'b101_101_111_100;
            5'd2: text_row = 12'b111_101_111_110;
            5'd3: text_row = 12'b101_101_101_100;
            5'd4: text_row = 12'b101_111_101_111;
            default: text_row = 12'b0;
        endcase
    end
    // Four 3-pixel letters with one pixel gap, drawn in a 15px span.
    reg sign_ink;
    always @* begin
        sign_ink = 1'b0;
        case (sign_x)
            5'd0: sign_ink=text_row[11]; 5'd1: sign_ink=text_row[10]; 5'd2: sign_ink=text_row[9];
            5'd4: sign_ink=text_row[8];  5'd5: sign_ink=text_row[7];  5'd6: sign_ink=text_row[6];
            5'd8: sign_ink=text_row[5];  5'd9: sign_ink=text_row[4];  5'd10: sign_ink=text_row[3];
            5'd12: sign_ink=text_row[2]; 5'd13: sign_ink=text_row[1]; 5'd14: sign_ink=text_row[0];
            default: sign_ink=1'b0;
        endcase
    end
    assign home_text = (home_wy>= 8'd79 && home_wy<= 8'd83 && home_wx>= 8'd106 && home_wx<= 8'd120) && sign_ink;

    // 16x16 character sprite.
    // 0 transparent, 1 outline, 2 clothing/hair, 3 skin/hat/shoes.
    wire sprite_area = sx>=8'd72 && sx<8'd88 &&
                       sy>=8'd52 && sy<8'd68;
    wire [3:0] spx = sx[3:0] - 4'd8;
    wire [3:0] spy = sy[3:0] - 4'd4;

    wire mirror_art = (facing == LEFT) ||
                      (!facing[1] && walking && !walk_phase[3]);
    wire [3:0] art_x = mirror_art ? ~spx : spx;

    reg [31:0] sprite_row;
    always @* begin
        sprite_row = 32'd0;
        case (facing)
            DOWN, UP: begin
                case (spy)
                    4'd0: sprite_row = 32'h00000000;
                    4'd1: sprite_row = 32'h00155400;
                    4'd2: sprite_row = 32'h017ffd40;
                    4'd3: sprite_row = 32'h01ffff40;
                    4'd4: sprite_row = facing[0] ?
                            32'h01555540 : 32'h05555550;
                    4'd5: sprite_row = facing[0] ?
                            32'h01aaaa40 : 32'h0077dd00;
                    4'd6: sprite_row = facing[0] ?
                            32'h01aaaa40 : 32'h007ffd00;
                    4'd7: sprite_row = 32'h00555500;

                    // Blue shirt and swinging arms.
                    4'd8: sprite_row = walking ?
                            32'h006aa9d0 : 32'h016aa940;
                    4'd9: sprite_row = walking ?
                            32'h006aa9d0 : 32'h076aa9d0;

                    // UP: lowered black waistline.
                    // DOWN: original shirt detail.
                    4'd10: sprite_row = facing[0] ?
                             32'h075555d0 : 32'h076969d0;

                    // Brown trousers start at row 11.
                    4'd11: sprite_row = walking ?
                             32'h076aa900 : 32'h016aa940;
                    4'd12: sprite_row = 32'h00696900;

                    // White shoes and black soles.
                    4'd13: sprite_row = 32'h007d7d00;
                    4'd14: sprite_row = walking ?
                            32'h00545500 : 32'h00555500;
                    4'd15: sprite_row = walking ?
                            32'h00001500 : 32'h00000000;
                    default: sprite_row = 32'd0;
                endcase
            end

            LEFT, RIGHT: begin
                case (spy)
                    4'd0: sprite_row = 32'h00000000;
                    4'd1: sprite_row = 32'h00155400;
                    4'd2: sprite_row = 32'h007ffd40;
                    4'd3: sprite_row = 32'h007fffd0;
                    4'd4: sprite_row = 32'h00555554;
                    4'd5: sprite_row = 32'h006af740;
                    4'd6: sprite_row = 32'h006aff40;
                    4'd7: sprite_row = 32'h0017f500;
                    4'd8: sprite_row = 32'h0056a900;
                    4'd9: sprite_row = 32'h01f69d00;
                    4'd10: sprite_row = 32'h01f69d00;

                    // Brown trousers.
                    4'd11: sprite_row = 32'h00569400;
                    4'd12: sprite_row = 32'h001aa400;

                    // White shoes and walking animation.
                    4'd13: sprite_row = !walking ?
                            32'h001f7d00 :
                            (walk_phase[3] ?
                            32'h007d1f40 : 32'h0007d000);
                    4'd14: sprite_row = !walking ?
                            32'h00155500 :
                            (walk_phase[3] ?
                            32'h01541540 : 32'h00155400);
                    4'd15: sprite_row = !walking ?
                             32'h00000000 :
                             (walk_phase[3] ?
                              32'h00000000 : 32'h00141400);
                    default: sprite_row = 32'd0;
                endcase
            end
            default: sprite_row = 32'd0;
        endcase
    end

    // Stage 1: select eight-pixel sprite half.
    reg [15:0] sprite_half_q;
    reg [2:0] art_x_q;
    reg [1:0] sprite_band_q;
    reg sprite_area_q, shadow_q;

    always @(posedge clk) begin
        sprite_half_q <= art_x[3] ?
                         sprite_row[15:0] : sprite_row[31:16];
        art_x_q <= art_x[2:0];

        // Row 11 uses brown clothing but retains cream hands.
        sprite_band_q <= (spy == 4'd11) ?
                          2'd1 : spy[3:2];

        sprite_area_q <= sprite_area;
        shadow_q <= (sx>=8'd75 && sx<=8'd84 &&
                     sy>=8'd65 && sy<=8'd67);
    end

    wire [1:0] sprite_pixel =
        sprite_half_q[{~art_x_q, 1'b0} +: 2];

    // Stage 2: sprite colour decoding.
    reg [2:0] sprite_overlay_q;

    always @(posedge clk) begin
        if (sprite_area_q && (sprite_pixel != 2'd0)) begin
            case (sprite_pixel)
                // Black outline.
                2'd1: sprite_overlay_q <= 3'd1;

                // Blue shirt or brown hair/trousers.
                2'd2: sprite_overlay_q <=
                          sprite_band_q[0] ? 3'd6 : 3'd2;

                // Red cap, white shoes or cream skin.
                2'd3: sprite_overlay_q <=
                          (sprite_band_q == 2'd0) ? 3'd4 :
                          (sprite_band_q == 2'd3) ? 3'd7 :
                                                   3'd3;

                default: sprite_overlay_q <= 3'd0;
            endcase
        end else if (shadow_q)
            sprite_overlay_q <= 3'd5;
        else
            sprite_overlay_q <= 3'd0;
    end

    // Stage 3: render scenery and landmarks in parallel. Only material
    // indices cross this stage; RGB is not propagated through each layer.
    reg [3:0] scenery_q;
    reg [1:0] landmark_q;
    reg [2:0] sprite_overlay_d;
    always @(posedge clk) begin
        scenery_q <= scenery;
        landmark_q <= landmark;
        sprite_overlay_d <= sprite_overlay_q;
    end

    // Stage 4: compose the indexed layers and decode the single palette.
    // Landmark code 1/2/3 maps directly to material 9/14/11.
    wire [3:0] landmark_material = {1'b1, ~landmark_q[0], landmark_q[1], landmark_q[0]};
    wire [3:0] material = (sprite_overlay_d != 3'd0) ? {1'b1, sprite_overlay_d} :
                          (landmark_q != 2'd0) ? landmark_material : scenery_q;
    // Native 2 bits per R/G/B channel: 0, 85, 170, 255 nominal intensity.
    // Palette constants are deliberately simple; synthesis implements a
    // small combinational decoder, not a RAM or an external lookup table.
    reg [5:0] rgb_next;
    always @* begin
        case (material)
            C_INK:        rgb_next = 6'b00_00_00;
            C_GRASS:      rgb_next = 6'b10_11_01;
            C_GRASS_DARK: rgb_next = 6'b01_10_01;
            C_TREE:       rgb_next = 6'b00_01_00;
            C_LEAF:       rgb_next = 6'b01_10_00;
            C_BARK:       rgb_next = 6'b10_01_00;
            C_SAND:       rgb_next = 6'b11_10_01;
            C_ROCK:       rgb_next = 6'b10_10_10;
            C_WATER:      rgb_next = 6'b00_01_10;
            C_FOAM:       rgb_next = 6'b01_11_11;
            C_RED:        rgb_next = 6'b11_01_01;
            C_YELLOW:     rgb_next = 6'b11_11_01;
            C_CREAM:      rgb_next = 6'b11_11_10;
            C_BLUE:       rgb_next = 6'b01_01_10;
            C_SHADOW:     rgb_next = 6'b01_01_01;
            C_WHITE:      rgb_next = 6'b11_11_11;
            default:      rgb_next = 6'b00_00_00;
        endcase
    end
    reg [5:0] pixel_colour;
    always @(posedge clk) pixel_colour <= rgb_next;
    assign {R,G,B} = active_pipe[3] ? pixel_colour : 6'b0;
    wire _unused_ok = &{1'b0, ena, uio_in, ui_in[6:5],
                         pix_x[1:0], pix_y[1:0]};
endmodule
`default_nettype wire
