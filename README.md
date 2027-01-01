# Gatewise

Gatewise is a design tool for digital logic built from standard ICs: a design starts as gates and blocks (latches, muxes), is mapped onto real chips, and both are simulated and kept in step. It is meant for retro-computing and other boards of 74-series parts, synchronous or not.

It runs in a browser, as Wasm; a native program comes second.

It is not a teaching tool, and not for FPGAs or ASICs.

**Status:** early. It reads netlists ([docs/netlist.md](docs/netlist.md)) and simulates those of logical gates, latches, flip-flops and tri-state buffers, and of three chips: 74HC138, 74HC161 and 74HC574. More chips, their electrical side and a display are still to come. The design, with what is decided and what is open, is in [docs/design.md](docs/design.md).

## Building

Zig 0.17.0.

```sh
zig build test    # the tests, and that it builds for the browser
```

## Licence

AGPL-3.0-or-later ([LICENSE](LICENSE)).
