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
| `supply <net> <voltage>` | That net is held at the voltage. |
| `<part> <type or value>` | There is such a part. |
| `net <name> [in\|out] <pins and properties>` | These pins are joined. |

**Parts.** A part's name has a number in it (`U1`). `R` and a number is a resistor and `C` and a number a capacitor, each followed by its value; all others are followed by their type. Whether there is such a type, and such a pin, is for the library of parts to say, not the reader.

**Nets.** A net has one `net` line, so that two nets given the same name by mistake are not joined. A pin is a part and the pin's name or number, `U1.CP` or `U1.2`, and is on one net only. The reader does not know that those two may be the same pin. `in` is driven from outside the design, `out` is read there. `trace=` is the length of the wire, `c=` the capacitance it adds.

**Values** are a number and a unit with no space between: `1ps`, `2.5ns`, `40mm`, `5V`. For resistors and capacitors the unit may be left out and its prefix kept: `4.7k`, `100n`. `u` is taken for `µ`.

**Names** are told apart by case. Those of parts and nets have no `.` or `=` in them.

Mistakes do not stop the reader: each is told with its line and column, and the rest is read.
