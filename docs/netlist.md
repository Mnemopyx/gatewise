# The netlist format

UTF-8 text, a statement a line. Words are separated by spaces or tabs. A word that begins with `#` starts a comment, to the end of the line. An indented line goes on with the one above. Statements may come in any order.

```
design decoder_glitch
quantum 1ps
supply VCC 5V
supply GND 0V

U1 74HC161
U2 74HC138
U3 74HC574
R1 4.7k

net CLK in U1.CP
net A0     U1.Q0 U2.A0
net SEL    U2.Y3 U3.CP trace=40mm
net D0     U3.D0 R1.1 c=50pF
net Q0 out U3.Q0
net VCC    U1.16 U2.16 U3.20
           R1.2
net GND    U1.8 U2.8 U3.10
```

| Statement | Says |
|---|---|
| `design <name>` | What the design is called. May be left out. |
| `quantum <time>` | The step of time; 1 ps where it is left out. |
| `delay <time>` | What a gate takes that has no delay of its own; one quantum where it is left out. |
| `supply <net> <voltage>` | That net is held at the voltage. |
| `<part> <type or value> [properties]` | There is such a part. |
| `net <name> [in\|out] <pins and properties>` | These pins are joined. |

**Parts.** A part's name has a number in it (`U1`). `R` and a number is a resistor and `C` and a number a capacitor, each followed by its value; all others are followed by their type. Whether there is such a type, and such a pin, is for the library of parts to say, not the reader.

A part that is no resistor or capacitor may have properties: `rise=` and `fall=`, how long its output takes to go high and low; `delay=`, both at once; and `start=0` or `start=1`, the level its output has shown for long when time begins, which is unknown without it.

**Nets.** A net has one `net` line, so that two nets given the same name by mistake are not joined. A pin is a part and the pin's name or number, `U1.CP` or `U1.2`, and is on one net only. The reader does not know that those two may be the same pin. `in` is driven from outside the design, `out` is read there. `trace=` is the length of the wire, `c=` the capacitance it adds; logical nets use neither. `pull=up` or `pull=down` is its level where nothing drives it, as a resistor to a supply gives it too.

**Values** are a number and a unit with no space between: `1ps`, `2.5ns`, `40mm`, `5V`. For resistors and capacitors the unit may be left out and its prefix kept: `4.7k`, `100n`. `u` is taken for `µ`.

**Names** are told apart by case. Those of parts and nets have no `.` or `=` in them.

## Logical gates

These can be simulated. Anything else, such as the chips above, is read but not run yet.

| Type | Pins |
|---|---|
| `inverter`, `buffer` | `A`, `Y` |
| `and2` to `and8`, and so `nand`, `or`, `nor`, `xor`, `xnor` | `A`, `B` … `H`, `Y` |
| `tristate` | `A`, `EN`, `Y`: drives `Y` while `EN` is 1 |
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

## Mistakes

Mistakes do not stop the reader: each is told with its line and column, and the rest is read.
