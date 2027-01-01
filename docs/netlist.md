# The netlist format

UTF-8 text, a statement a line. Words are separated by spaces or tabs. A word that begins with `#` starts a comment, to the end of the line. An indented line goes on with the one above. Statements may come in any order. There are examples in [examples](../examples).

```
design decoder_glitch
quantum 1ps
supply VCC 5V
supply GND 0V

U1 74HC161
U2 74HC138
U3 74HC574
G1 buffer delay=1ns       # the line A that is late
R1 4.7k

net CLR in U1.CLR
net CLK in U1.CLK
net QA     U1.QA G1.A
net A      G1.Y U2.A
net B      U1.QB U2.B
net C      U1.QC U2.C
net SEL    U2.Y5 U3.CLK trace=40mm
net HIGH   R1.1 U3.1D c=50pF
net Q  out U3.1Q
net VCC    U1.16 U1.LOAD U1.ENP U1.ENT U2.16 U2.G1 U3.20 R1.2
net GND    U1.8 U1.A U1.B U1.C U1.D U2.8 U2.G2A U2.G2B U3.10 U3.OE
           U3.2D U3.3D U3.4D U3.5D U3.6D U3.7D U3.8D
```

| Statement | Says |
|---|---|
| `design <name>` | What the design is called. May be left out. |
| `quantum <time>` | The step of time; 1 ps where it is left out. |
| `delay <time>` | What a gate takes that has no delay of its own; one quantum where it is left out. |
| `timing min`, `typ` or `max` | Which of their delays the parts are simulated with; the typical where it is left out. |
| `supply <net> <voltage>` | That net is held at the voltage. |
| `<part> <type or value> [properties]` | There is such a part. |
| `net <name> [in\|out] <pins and properties>` | These pins are joined. |
| `drive <net> <level> <level>@<time> …` | What the world outside drives an `in` to. |
| `show <nets>` | What to look at first. |

**Parts.** A part's name has a number in it (`U1`). `R` and a number is a resistor and `C` and a number a capacitor, each followed by its value; all others are followed by their type. Whether there is such a type, and such a pin, is for the library of parts to say, not the reader.

A gate may have properties: `rise=` and `fall=`, how long its output takes to go high and low; `delay=`, both at once; and `start=0` or `start=1`, the level its output has shown for long when time begins, which is unknown without it. `min=` and `max=` are the shortest and the longest its delay may be, and `timing=max` has this part, which may be a chip, simulated with its longest, whatever the others are.

**Nets.** A net has one `net` line, so that two nets given the same name by mistake are not joined. A pin is a part and the pin's name or number, `U1.CP` or `U1.2`, and is on one net only. The reader does not know that those two may be the same pin; the simulation does, and tells it. `in` is driven from outside the design, `out` is read there. `trace=` is the length of the wire, `c=` the capacitance it adds; logical nets use neither. `pull=up` or `pull=down` is its level where nothing drives it, as a resistor to a supply gives it too. `gap=5ns` asks that nothing drive the net for so long between one output and the next, even if the one lets go as late as it may and the other drives as early; `gap=0ns`, that there never be two at once. Where it was not so is told once it has run.

**Driven from outside.** `drive CLR 0 1@200ns` holds `CLR` low from before time begins, and high from 200 ns on. The levels are `0`, `1`, `x` for unknown and `z` for let go; only the first may be without a time, and times go up. An `in` without a `drive` is unknown. A clock that never ends is a gate, not a `drive`: an inverter that feeds itself, here of 1 MHz.

```
CK1 inverter delay=500ns start=0
net CLK CK1.A CK1.Y
```

**What to look at.** `show CLK BUS Q` names nets or words, in their order. Nets whose names differ only in the number at the end are a word, so `BUS` is `BUS0`, `BUS1` and so on, the lowest bit first; it may begin at 1 and have 64 bits. Without a `show`, it is what is `in` or `out`, or else the first nets there are.

**Values** are a number and a unit with no space between: `1ps`, `2.5ns`, `40mm`, `5V`. For resistors and capacitors the unit may be left out and its prefix kept: `4.7k`, `100n`. `u` is taken for `µ`.

**Names** are told apart by case. Those of parts and nets have no `.` or `=` in them.

## Logical gates

| Type | Pins |
|---|---|
| `inverter`, `buffer` | `A`, `Y` |
| `and2` to `and8`, and so `nand`, `or`, `nor`, `xor`, `xnor` | `A`, `B` … `H`, `Y` |
| `tristate` | `A`, `EN`, `Y`: drives `Y` while `EN` is 1 |
| `pull` | `A`, `EN`, `Y`: a pull that is switched: while `EN` is 1 it pulls `Y` to the level of `A`, and whatever else drives wins |
| `latch` | `D`, `G`, `Q`: follows `D` while `G` is 1 |
| `flipflop` | `D`, `CP`, `Q`: takes `D` when `CP` rises |

A latch of two gates, and a ring that needs no input:

```
delay 10ns
G1 nor2
G2 nor2 rise=9ns fall=7ns
net R in  G1.A
net S in  G2.A
net Q out G1.Y G2.B
net QN    G2.Y G1.B

N1 inverter delay=8ns start=1
N2 inverter delay=8ns start=0
N3 inverter delay=8ns start=1
net A N1.Y N2.A
net B N2.Y N3.A
net C N3.Y N1.A
```

## Chips

| Type | Pins, in the order of their numbers |
|---|---|
| `74x138`, `74HC138` | `A` `B` `C` `G2A` `G2B` `G1` `Y7` `GND` `Y6` `Y5` `Y4` `Y3` `Y2` `Y1` `Y0` `VCC` |
| `74x04`, `74x14` | `1A` `1Y` `2A` `2Y` `3A` `3Y` `GND` `4Y` `4A` `5Y` `5A` `6Y` `6A` `VCC` |
| `74x161`, `74HC161` | `CLR` `CLK` `A` `B` `C` `D` `ENP` `GND` `LOAD` `ENT` `QD` `QC` `QB` `QA` `RCO` `VCC` |
| `74x245`, `74HC245` | `DIR` `A1` … `A8` `GND` `B8` … `B1` `OE` `VCC` |
| `74x574`, `74HC574` | `OE` `1D` … `8D` `GND` `CLK` `8Q` … `1Q` `VCC` |

These are TI's names. Nexperia's do as well (`CP`, `MR`, `A0`, `Q0`), and so does the number. Names have no mark for what acts when low: `CLR`, `LOAD`, `OE`, `G2A`, `G2B`, and the outputs of the 138. Diagrams are to show it.

`74x161` is the counter in no logic family yet, and `74HC161` the same in one. Without a family all its delays are that of the design, or its own `delay=`. In a family they are the typical ones of its data sheet, at 25 °C: for HC at 4.5 V and 50 pF, for LS at 5 V and the 15 or 45 pF its sheets use. It has no properties but `timing=`. A chip's `VCC` and `GND` must be on a supply of 5 V, say, and one of 0 V, and all its inputs on some net, but for those of LS.

| | In no family | HC | LS |
|---|---|---|---|
| Six inverters | `74x04` | | `74LS04` |
| The same with open outputs, which drive low or let go | `74x05` | | `74LS05` |
| The same with Schmitt inputs | `74x14` | | `74LS14` |
| Decoder | `74x138` | `74HC138` | `74LS138` |
| Counter | `74x161` | `74HC161` | `74LS161` (the 161A) |
| Transceiver | `74x245` | `74HC245` | `74LS245` |
| Register, each input next to its output | `74x374` | | `74LS374` |
| Register, inputs on one side | `74x574` | `74HC574` | |

**Inputs of LS** drive their net, lightly. Whatever else drives the net wins. Where nothing does, LS inputs take it for high, and others cannot tell: to them it is unknown. So an LS input on no net is high, and no mistake. A resistor from a net to ground has to take what its LS inputs drive, 0.4 mA for most. If that makes more than 0.8 V across it, the net is unknown while nothing else drives it, and this is told. `pull=down` has no value, and holds the net low whatever is on it.

## Links and keepers

| Type | Pins |
|---|---|
| `link` | `A`, `B`: a wire link, or a jumper that is in place |
| `keeper` | `A`: a bus hold: where nothing drives the net, it stays at the level it had |
| `shunt8` | `A1` … `A8`, `B1` … `B8`, across from each other in a 16-pin DIP |

The nets on both sides of a link are one net under two names: what drives, pulls or supplies the one does so for the other, with no delay between. A pin that leads to nothing is no mistake.

## Pins of other kinds

- **An input with a pull inside the part** may be left on no net. On a net that nothing drives, it is that net's pull.
- **A pin that is input and output,** as `A1` of a 245, goes on a net like any other, and the chip drives it or reads it as it is told to. It may be on no net. It may also be on a supply, which is a conflict if the chip then drives it the other way.
- **A pin that is not connected (NC)** may have a net on it, which ends there.
- **A passive pin,** such as the end of a resistor, neither drives nor reads.

## Mistakes

Mistakes do not stop the reader: each is told with its line and column, and the rest is read.
