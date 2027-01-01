# Gatewise

Gatewise is a design tool for digital logic built from standard ICs: a design starts as gates and blocks (latches, muxes), is mapped onto real chips, and both are simulated and kept in step. It is meant for retro-computing and other boards of 74-series parts, synchronous or not.

It runs in a browser, as Wasm; a native program comes second.

It is not a teaching tool, and not for FPGAs or ASICs.

**Status:** early. It reads netlists ([docs/netlist.md](docs/netlist.md)) and simulates those of logical gates, latches, flip-flops and tri-state buffers, and of a first few chips of the 74 series, in HC and LS. A first view opens a netlist and shows the waveforms of the nets one chooses. More chips, their electrical side and drawing a design are still to come. The design, with what is decided and what is open, is in [docs/design.md](docs/design.md).

## Building

Zig 0.17.0.

```sh
zig build test                 # the tests, and that it builds for the browser
zig build -Doptimize=small     # zig-out/gatewise.html: the waveforms, in one page to open
```

The page begins with a small computer. *Open*, or a file dropped on it, shows a netlist of your own, such as those in [examples](examples); *Nets* chooses what is shown, and has the mistakes in the netlist, if any.

The page draws with WebGPU, or with WebGL2 where the browser has no WebGPU. `gatewise.html#webgl2` and `gatewise.html#webgpu` ask for one of them.

## Licence

AGPL-3.0-or-later ([LICENSE](LICENSE)). The font in `src/font` is Inter, under the SIL Open Font License ([its licence](src/font/inter-licence.txt)). HarfBuzz, which the build fetches, has a licence like MIT's.
