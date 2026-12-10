## How it works

This project implements a retro Pokémon Yellow-inspired 2D exploration game using Verilog and VGA output, designed to fit within a single Tiny Tapeout tile.

The player remains centered on the screen while the surrounding environment scrolls in any of the four cardinal directions. The world contains procedurally generated trees, rocks, flowers, ponds and grass. These objects are generated deterministically from world coordinates, ensuring that previously visited locations remain consistent.

The starting area contains fixed, recognizable scenery that distinguishes it from the procedurally generated surroundings. A dedicated reset button returns the player to this starting location.

The display operates at a VGA resolution of 640 × 480 pixels, using scaled pixel-art graphics. To minimize hardware area, the design uses simple combinational logic, coordinate hashing and compact registers without requiring a framebuffer, external memory or multipliers.

## How to test

Connect the VGA output to a compatible display or run the design in the VGA Playground.

Use the following active-high input pins to control the player:

- `ui[0]`: Move left
- `ui[1]`: Move right
- `ui[2]`: Move up
- `ui[3]`: Move down
- `ui[7]`: Reset to the starting location

Hold any directional input high to continuously walk in that direction. Release the input to stop moving.

Walk around the environment to observe the scrolling scenery and procedurally generated objects. Return along the same route to verify that the scenery remains consistent.

Activate the reset input to verify that the player returns to the original starting area.

## External hardware

- Tiny VGA PMOD for VGA video output.
- VGA-compatible monitor.
- Five push buttons or switches for directional movement and resetting the player.

No external memory, graphics processor or gamepad controller is required. The design can also be tested entirely within the VGA Playground without physical hardware.

## References and acknowledgements

This project was developed using the following open-source projects and resources as references:

- [Tiny Breakout by zvea](https://github.com/zvea/tiny-breakout) — reference for the Tiny Tapeout hardware interface, input mapping and VGA implementation.
- [VGA Playground](https://vga-playground.com/) — development and simulation environment for Verilog-based VGA graphics.
- VGA example code by Renaldas Zioma (2024), based on the VGA examples by Uri Shaked, licensed under the Apache License 2.0.

The visual design is inspired by the retro pixel-art aesthetic of Pokémon Yellow. All game graphics are generated directly using Verilog rather than original Pokémon graphical assets.

OpenAI's ChatGPT was used as an AI-assisted development tool to help implement the procedural world generation, scrolling mechanics, character animation, hardware optimizations and project documentation.

## License

This project is licensed under the [Apache License, Version 2.0](https://www.apache.org/licenses/LICENSE-2.0).

SPDX-License-Identifier: Apache-2.0

Original copyright notices and applicable license notices from referenced and adapted source code are retained.
