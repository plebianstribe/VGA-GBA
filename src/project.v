/*
 * Endless Yellow Walk - original procedural pixel-art VGA demo.
 * Top-level interface based on the Tiny Tapeout VGA example.
 * VGA example: Copyright (c) 2024 Renaldas Zioma / Uri Shaked.
 * SPDX-License-Identifier: Apache-2.0
 *
 * Playground: https://vga-playground.com/?preset=gamepad
 * Replace project.v only. Keep hvsync_generator.v and gamepad_pmod.v.
 * Direct: ui[0]=left, [1]=right, [2]=up, [3]=down, [7]=home.
 * Gamepad: D-pad to walk; START to return home.
 * Gamepad PMOD: ui[4]=latch, [5]=clock, [6]=data.
 *
 * 640x480 VGA, 160x120 logical pixels, 4x integer scaling.
 * No framebuffer, CPU, external RAM, division or multiplication.
 */
`default_nettype none

module tt_um_vga_example (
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
    assign uo_out = {hsync, B[0], G[0], R[0], vsync, B[1], G[1], R[1]};
    assign uio_out = 8'b0;
    assign uio_oe = 8'b0;

    // Standard Playground / Tiny Tapeout Gamepad PMOD interface.
    wire btn_left  = ui_in[0];
    wire btn_right = ui_in[1];
    wire btn_up    = ui_in[2];
    wire btn_down  = ui_in[3];
    wire btn_home  = ui_in[7];

  wire _unused_ok = &{
      1'b0,
      ena,
      uio_in,
      ui_in[6:4],
      pix_x[1:0],
      pix_y[1:0],
      hash[31:8],
      hash[3:0],
      region[31:4],
      region[0],
      shifted_sprite[31:2]
  };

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
    reg [31:0] camera_x, camera_y;
    reg [1:0] facing;
    reg walking;
    reg [3:0] walk_phase;
    reg vsync_d;
    wire frame_tick = vsync & ~vsync_d;

    // All state uses the pixel clock. Update once per frame in blanking.
    // One logical pixel/frame = 4 VGA pixels/frame at nominal 60 Hz.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            vsync_d <= 1'b0;
            camera_x <= 32'd0;
            camera_y <= 32'd0;
            facing <= DOWN;
            walking <= 1'b0;
            walk_phase <= 4'd0;
        end else begin
            vsync_d <= vsync;
            if (frame_tick) begin
                if (btn_home) begin
                    camera_x <= 32'd0;
                    camera_y <= 32'd0;
                    facing <= DOWN;
                    walking <= 1'b0;
                    walk_phase <= 4'd0;
                end else if (requested_move) begin
                    facing <= requested_dir;
                    walking <= 1'b1;
                    walk_phase <= walk_phase + 4'd1;
                    case (requested_dir)
                        UP:    camera_y <= camera_y - 32'd1;
                        DOWN:  camera_y <= camera_y + 32'd1;
                        LEFT:  camera_x <= camera_x - 32'd1;
                        RIGHT: camera_x <= camera_x + 32'd1;
                        default: ;
                    endcase
                end else begin
                    walking <= 1'b0;
                    walk_phase <= 4'd0;
                end
            end
        end
    end

    // The low two VGA bits are discarded to make crisp 4x4 pixels.
    wire [7:0] sx = pix_x[9:2];
    wire [7:0] sy = pix_y[9:2];
    wire [31:0] wx = camera_x + {24'd0, sx};
    wire [31:0] wy = camera_y + {24'd0, sy};
    wire [27:0] tx = wx[31:4];
    wire [27:0] ty = wy[31:4];
    wire [3:0] lx = wx[3:0];
    wire [3:0] ly = wy[3:0];

    // Two-bit channels: four Game Boy-inspired shades + accent colours.
    localparam [5:0] INK    = 6'b00_01_00;
    localparam [5:0] DARK   = 6'b01_10_00;
    localparam [5:0] GRASS  = 6'b10_11_01;
    localparam [5:0] LIGHT  = 6'b11_11_10;
    localparam [5:0] GOLD   = 6'b11_10_00;
    localparam [5:0] EARTH  = 6'b10_10_01;
    localparam [5:0] WATER  = 6'b01_10_10;
    localparam [5:0] FOAM   = 6'b10_11_11;
    localparam [5:0] STONE  = 6'b10_10_10;
    localparam [3:0] T_GRASS=0, T_TUFT=1, T_TREE=2, T_FLOWER=3,
                     T_ROCK=4, T_WATER=5, T_PATH=6, T_FENCE=7;

    // Deterministic coordinate hash. Shift/add/xor mixing; no PRNG state.
    // Both coordinates affect every tile; walking back restores scenery.
    function [31:0] tile_hash;
        input [27:0] x;
        input [27:0] y;
        reg [31:0] a, b, h;
        begin
            a = {4'b0,x};
            b = {4'b0,y};
            h = (a + (a << 7) + (a << 15)) ^
                (b + (b << 11) + (b << 19)) ^ 32'h9e3779b9;
            h = h + (h << 3);
            h = h ^ (h >> 11);
            h = h + (h << 15);
            h = h ^ (h >> 13);
            tile_hash = h ^ (h >> 7);
        end
    endfunction
    wire [31:0] hash = tile_hash(tx,ty);
    // Larger 4x4-tile zones slightly vary the object distribution.
    wire [31:0] region = tile_hash({2'b0,tx[27:2]}, {2'b0,ty[27:2]});
    // Exactly the original 160x120 viewport is hand-authored. The
    // partial tile at the bottom is clipped at y=120, not extended.
    wire home_pixel = (wx < 32'd160) && (wy < 32'd120);
    reg [3:0] tile;
    reg [39:0] home_row;
    always @* begin
        home_row = 40'h0;
        case (ty[2:0])
            3'd0: home_row = 40'h2231021322;
            3'd1: home_row = 40'h2000060552;
            3'd2: home_row = 40'h2000060552;
            3'd3: home_row = 40'h6666666666;
            3'd4: home_row = 40'h3100660031;
            3'd5: home_row = 40'h2700660002;
            3'd6: home_row = 40'h2730660132;
            3'd7: home_row = 40'h2230663222;
            default: home_row = 40'h0;
        endcase
        if (home_pixel) begin
            // Select one nibble, leftmost map digit is tile x=0.
            case (tx[3:0])
                4'd0: tile = home_row[39:36];
                4'd1: tile = home_row[35:32];
                4'd2: tile = home_row[31:28];
                4'd3: tile = home_row[27:24];
                4'd4: tile = home_row[23:20];
                4'd5: tile = home_row[19:16];
                4'd6: tile = home_row[15:12];
                4'd7: tile = home_row[11:8];
                4'd8: tile = home_row[7:4];
                4'd9: tile = home_row[3:0];
                default: tile = T_GRASS;
            endcase
        end else begin
            // Mostly open meadows, with occasional denser groves/pools.
            case (hash[7:4])
                4'd0,4'd1: tile = T_TREE;
                4'd2,4'd3,4'd4: tile = T_TUFT;
                4'd5: tile = T_FLOWER;
                4'd6: tile = T_ROCK;
                4'd7: tile = (region[3:1]==3'b000) ? T_WATER : T_GRASS;
                4'd8: tile = (region[3:1]==3'b000) ? T_WATER : T_TUFT;
                4'd9: tile = (region[3:1]==3'b001) ? T_TREE : T_GRASS;
                default: tile = T_GRASS;
            endcase
        end
    end

    // Tile graphics. Every pixel is computed directly from tile-local x/y.
    reg [5:0] scenery;
    always @* begin
        scenery = GRASS;
        case (tile)
            T_GRASS: begin
                if (((lx==3)&&(ly==5)) || ((lx==12)&&(ly==11)))
                    scenery = DARK;
            end
            T_TUFT: begin
                if (((ly==5)&&(lx==2 || lx==6 || lx==10 || lx==14)) ||
                    ((ly==6)&&(lx==3 || lx==5 || lx==11 || lx==13)) ||
                    ((ly==7)&&(lx==4 || lx==12)) ||
                    ((ly==11)&&(lx==1 || lx==5 || lx==9 || lx==13)) ||
                    ((ly==12)&&(lx==2 || lx==4 || lx==10 || lx==12)) ||
                    ((ly==13)&&(lx==3 || lx==11))) scenery = DARK;
            end
            T_TREE: begin
                // Trunk, shadow, rounded stepped canopy, highlight.
                if (ly>=13 && ly<=14 && lx>=3 && lx<=12) scenery = DARK;
                if (ly>=10 && ly<=13 && lx>=6 && lx<=9) begin
                    scenery = INK;
                    if (lx==7 || lx==8) scenery = EARTH;
                end
                if ((ly>=2 && ly<=10 && lx>=2 && lx<=13) ||
                    (ly>=1 && ly<=11 && lx>=4 && lx<=11)) begin
                    scenery = INK;
                    if ((ly>=3 && ly<=9 && lx>=3 && lx<=12) ||
                        (ly>=2 && ly<=10 && lx>=5 && lx<=10)) begin
                        scenery = DARK;
                        if ((ly>=3 && ly<=6 && lx>=4 && lx<=10) ||
                            (ly==7 && lx>=5 && lx<=8)) scenery = GRASS;
                        if ((ly==4 && lx>=5 && lx<=7) ||
                            (ly==5 && lx==4)) scenery = LIGHT;
                        if (ly==8 && (lx==4 || lx==9 || lx==11)) scenery = INK;
                    end
                end
            end
            T_FLOWER: begin
                if ((lx==4 && ly>=6 && ly<=10) || (lx==11 && ly>=10 && ly<=14))
                    scenery = DARK;
                if ((lx>=3 && lx<=5 && ly>=3 && ly<=5) ||
                    (lx>=10 && lx<=12 && ly>=7 && ly<=9)) scenery = LIGHT;
                if ((lx==4 && ly==4) || (lx==11 && ly==8)) scenery = GOLD;
                if ((lx==3 && ly==8) || (lx==12 && ly==12)) scenery = DARK;
            end
            T_ROCK: begin
                if ((lx>=3 && lx<=12 && ly>=7 && ly<=12) ||
                    (lx>=5 && lx<=10 && ly>=5 && ly<=13)) begin
                    scenery = INK;
                    if (lx>=4 && lx<=11 && ly>=8 && ly<=11) scenery = STONE;
                    if (lx>=6 && lx<=9 && ly>=6 && ly<=9) scenery = LIGHT;
                    if (ly==11 && lx>=8 && lx<=11) scenery = EARTH;
                end
            end
            T_WATER: begin
                scenery = WATER;
                if ((ly==3 && lx>=2 && lx<=7) || (ly==11 && lx>=8 && lx<=13))
                    scenery = FOAM;
                if ((ly==4 && lx>=5 && lx<=9) || (ly==12 && lx>=11 && lx<=14))
                    scenery = DARK;
            end
            T_PATH: begin
                scenery = LIGHT;
                if ((lx==2 && ly==5) || (lx==10 && ly==13) ||
                    (lx==13 && ly==3)) scenery = EARTH;
            end
            T_FENCE: begin
                if ((ly>=5 && ly<=6) || (ly>=10 && ly<=11)) scenery = EARTH;
                if (lx>=6 && lx<=9 && ly>=3 && ly<=13) begin
                    scenery = INK;
                    if (lx==7 || lx==8) scenery = GOLD;
                end
            end
            default: scenery = GRASS;
        endcase
    end

    // Unique home landmarks, clipped to the initial screen in WORLD space.
    // Cottage: gold roof, pale wall, doorway, two dark windows.
    wire [5:0] hx = wx[5:0] - 6'd16;
    wire [5:0] hy = wy[5:0] - 6'd12;
    wire cottage = home_pixel && wx>=32'd16 && wx<32'd52 &&
                                   wy>=32'd12 && wy<32'd46;
    wire home_text;
    reg [5:0] land;
    always @* begin
        land = scenery;
        if (cottage) begin
            if (hx>=3 && hx<=32 && hy>=12 && hy<=32) begin
                land = LIGHT;
                if (hx==3 || hx==32 || hy==32) land = INK;
                else if (hy==30 || hy==31) land = EARTH;
                // Door and windows.
                if (hx>=14 && hx<=21 && hy>=21) begin
                    land = INK;
                    if (hx>=16 && hx<=19 && hy>=23 && hy<=31) land = DARK;
                    if (hx==19 && hy==27) land = GOLD;
                end
                if (((hx>=6 && hx<=11) || (hx>=24 && hx<=29)) &&
                    hy>=19 && hy<=25) begin
                    land = INK;
                    if (hy>=20 && hy<=24 && hx!=8 && hx!=26 && hy!=22)
                        land = FOAM;
                end
            end
            // Sloped roof, from the narrow ridge to the wide eaves.
            if (hy<=15 && hx>= (6'd15-hy) && hx<= (6'd20+hy)) begin
                land = GOLD;
                if (hy==0 || hy==15 || hx==(6'd15-hy) || hx==(6'd20+hy)) land = INK;
                else if (hy[1:0]==2'b11 || (hx[2:0]==3'b0 && hy[1:0]!=0)) land = EARTH;
            end
            // Chimney.
            if (hx>=25 && hx<=29 && hy>=1 && hy<=8) begin
                land = INK;
                if (hx>=26 && hx<=28 && hy>=2) land = EARTH;
            end
        end
        // A little front walk joins the house to the main crossroad.
        if (home_pixel && wx>=32'd30 && wx<=32'd37 && wy>=32'd46 && wy<32'd48)
            land = LIGHT;
        // The home sign at (98,76) is not generated elsewhere.
        if (home_pixel && wx>=32'd98 && wx<=32'd125 && wy>=32'd76 && wy<=32'd88) begin
            land = GOLD;
            if (wx==32'd98 || wx==32'd125 || wy==32'd76 || wy==32'd88) land = INK;
            else if (home_text) land = INK;
        end
        if (home_pixel && (wx==32'd110 || wx==32'd111 || wx==32'd112) &&
            wy>=32'd89 && wy<=32'd93) land = INK;
    end

    // Tiny 3x5 bitmap letters H O M E.
    reg [11:0] text_row;
    wire [4:0] sign_x = wx[4:0] - 5'd10; // 106 modulo 32 = 10
    wire [4:0] sign_y = wy[4:0] - 5'd15; // 79 modulo 32 = 15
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
    assign home_text = (wy>=32'd79 && wy<=32'd83 && wx>=32'd106 && wx<=32'd120) && sign_ink;

    // Original 16x16 character sprite; 0 transparent, 1 outline,
    // 2 gold clothing/hair, 3 light skin/hat. LEFT mirrors RIGHT.
    // The character remains at screen centre (80,60), never world-fixed.
    wire sprite_area = sx>=8'd72 && sx<8'd88 && sy>=8'd52 && sy<8'd68;
    wire [3:0] spx = sx[3:0] - 4'd8;
    wire [3:0] spy = sy[3:0] - 4'd4;
    wire [3:0] art_x = (facing==LEFT) ? ~spx : spx;
    reg [31:0] sprite_row;
    always @* begin
        sprite_row = 32'd0;
        case (facing)
            DOWN: begin
                case (spy)
                    4'd0: sprite_row = 32'h00000000;
                    4'd1: sprite_row = 32'h00155400;
                    4'd2: sprite_row = 32'h017ffd40;
                    4'd3: sprite_row = 32'h01ffff40;
                    4'd4: sprite_row = 32'h05555550;
                    4'd5: sprite_row = 32'h01dff740;
                    4'd6: sprite_row = 32'h01ffff40;
                    4'd7: sprite_row = 32'h007ffd00;
                    4'd8: sprite_row = 32'h016aa940;
                    4'd9: sprite_row = 32'h076aa9d0;
                    4'd10: sprite_row = 32'h076969d0;
                    4'd11: sprite_row = 32'h016aa940;
                    4'd12: sprite_row = 32'h00555500;
                    4'd13: sprite_row = !walking ? 32'h00696900 :
                        (walk_phase[3] ? 32'h00696900 : 32'h00696900);
                    4'd14: sprite_row = !walking ? 32'h00551500 :
                        (walk_phase[3] ? 32'h00551500 : 32'h00545500);
                    4'd15: sprite_row = !walking ? 32'h00000000 :
                        (walk_phase[3] ? 32'h00540000 : 32'h00001500);
                    default: sprite_row = 32'd0;
                endcase
            end
            UP: begin
                case (spy)
                    4'd0: sprite_row = 32'h00000000;
                    4'd1: sprite_row = 32'h00155400;
                    4'd2: sprite_row = 32'h017ffd40;
                    4'd3: sprite_row = 32'h01ffff40;
                    4'd4: sprite_row = 32'h01555540;
                    4'd5: sprite_row = 32'h01aaaa40;
                    4'd6: sprite_row = 32'h01aaaa40;
                    4'd7: sprite_row = 32'h00555500;
                    4'd8: sprite_row = 32'h016aa940;
                    4'd9: sprite_row = 32'h075555d0;
                    4'd10: sprite_row = 32'h077ffdd0;
                    4'd11: sprite_row = 32'h017ffd40;
                    4'd12: sprite_row = 32'h00555500;
                    4'd13: sprite_row = !walking ? 32'h00696900 :
                        (walk_phase[3] ? 32'h00696900 : 32'h00696900);
                    4'd14: sprite_row = !walking ? 32'h00551500 :
                        (walk_phase[3] ? 32'h00551500 : 32'h00545500);
                    4'd15: sprite_row = !walking ? 32'h00000000 :
                        (walk_phase[3] ? 32'h00540000 : 32'h00001500);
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
                    4'd11: sprite_row = 32'h00569400;
                    4'd12: sprite_row = 32'h00155400;
                    4'd13: sprite_row = !walking ? 32'h001a6900 :
                        (walk_phase[3] ? 32'h00690690 : 32'h00069000);
                    4'd14: sprite_row = !walking ? 32'h00155500 :
                        (walk_phase[3] ? 32'h01540550 : 32'h00155400);
                    4'd15: sprite_row = !walking ? 32'h00000000 :
                        (walk_phase[3] ? 32'h00000000 : 32'h00141400);
                    default: sprite_row = 32'd0;
                endcase
            end
            default: sprite_row = 32'd0;
        endcase
    end
    // 2-bit pixel selection from the current sprite scanline.
    wire [4:0] sprite_shift = {~art_x, 1'b0};
    wire [31:0] shifted_sprite = sprite_row >> sprite_shift;
    wire [1:0] sprite_pixel = shifted_sprite[1:0];
    reg [5:0] pixel_colour;
    always @* begin
        pixel_colour = land;
        // Small shadow under the character.
        if (sx>=8'd75 && sx<=8'd84 && sy>=8'd65 && sy<=8'd67)
            pixel_colour = DARK;
        if (sprite_area) begin
            case (sprite_pixel)
                2'd1: pixel_colour = INK;
                2'd2: pixel_colour = GOLD;
                2'd3: pixel_colour = LIGHT;
                default: ;
            endcase
        end
    end
    assign {R,G,B} = video_active ? pixel_colour : 6'b0;
endmodule
`default_nettype wire
