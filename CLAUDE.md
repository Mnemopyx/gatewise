# Gatewise: notes for working sessions

A design tool and simulator for digital logic built from standard ICs. [README.md](README.md) says what it is for; [docs/design.md](docs/design.md) is the design, and is kept in step with the code. Licence: AGPL-3.0-or-later.

## Working with Mnemopyx

- **Always "Mnemopyx":** the owner's only name in code, comments, docs, commits, pull requests and issues, whatever name their account shows.
- Never put model identifiers in files or commits.
- In the design, what Mnemopyx decided is marked with the date. The rest is a proposal and may be changed.

## Building and checking

Zig 0.17.0.

```sh
zig build test                        # all tests
zig build test -Dtest-filter=latch    # the tests about what changed
zig build ghdl-check -- 300           # random circuits and chips against GHDL (apt install ghdl), after a change to src/sim or src/parts
zig build -Doptimize=small            # zig-out/gatewise.html, the app in one page
node scripts/same-picture.js          # after that: WebGPU and WebGL2 draw alike (needs Playwright)
zig build bench                       # how fast the simulation is
zig build bench-live                  # what it costs to show a simulation at the objects of a large design
zig build computer                    # a small computer against GHDL: alike, and how fast (apt install ghdl-mcode ghdl-llvm)
```

Behind a proxy Zig cannot fetch: with Graven checked out beside, `python3 ../graven/scripts/zig-prefetch.py --root .` caches the packages.

Castle's IR may be used directly; whatever that takes is written here. Nothing goes into Castle that Castle has no use for itself (Mnemopyx, 2027-01-01).

Each part of Gatewise is a library of its own under `src/`, a module in `build.zig`. `app/web.zig` and `app/view.zig` are all that JavaScript may call; keep it small, as the interface is to be an app over WebGPU and not one of HTML and JavaScript.

A chip (`src/parts`) is written from its data sheet, which is named in it, and once more in VHDL from the same sheet (`bench/chips.vhd`), to be compared.

Expected results come from calculation or from datasheets, not from what an earlier run gave.

The browser comes first: all of `src` must build for `wasm32-freestanding` (`zig build test` checks it), so no threads, files or clocks there, and no 64-bit atomics.

## Git

Never force-push. If someone pushed first, merge their work in.
