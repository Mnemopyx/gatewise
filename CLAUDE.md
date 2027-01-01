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
```

Expected results come from calculation or from datasheets, not from what an earlier run gave.

The browser comes first: all of `src` must build for `wasm32-freestanding` (`zig build test` checks it), so no threads, files or clocks there, and no 64-bit atomics.

## Git

Never force-push. If someone pushed first, merge their work in.
