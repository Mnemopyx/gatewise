# Gatewise: design

Built so far: the netlist reader (`src/netlist`) and the ideal simulation of gates, latches and flip-flops (`src/sim`), not yet joined. **Decided** marks what Mnemopyx has settled, with the date; the rest is proposed.

## Purpose

**Decided (2027-01-01).** Digital logic simulation, synchronous and asynchronous, for retro-computing design, where a gate-level design may be realized by a network of standard ICs.

A designer starts with conceptual elements, such as latches and muxes, that contain gates. ICs are then mapped onto gates and signal lines, possibly in several ways. The two levels inform each other and are tracked against each other as the design changes.

## Where it runs

**Decided (2027-01-01).** In a browser, as Wasm, first; natively second.

Proposed:

- Gatewise is Zig compiled to `wasm32-freestanding`. It starts no thread, reads no file and asks no clock: the page gives it what it needs.
- The simulation runs in a worker, so that the page stays quick. One thread to begin with; several need shared memory, and so a page served as cross-origin isolated.
- The page holds a canvas and the little JavaScript that Wasm needs to reach the browser; it has no interface of its own.
- Castle compiles parts in the page too, so a design needs no server. Each kind of node is a Wasm module, which the browser's engine compiles; they share one memory and one table of functions.
- The same library serves a native program later, and with it MCP, which a page cannot offer directly.

Trials of 2027-01-01, in Chromium 159:

- Castle, unchanged, built for `wasm32-freestanding` (1.3 MB, 385 KB compressed), imports nothing. It compiled two small programs in the page in some 35 to 55 ms each, and both gave the right answer.
- Nodes run as one call for each kind took 1.2 ns each for 10,000 nodes, against 19 for an indirect call each and 21 for a call from JavaScript each.
- A small module was compiled and put in place of another in some 30 µs, what the nodes held being kept.
- gom4z's reactive layer does not build for this target yet: it starts threads and uses 64-bit atomics. Its type table, references, transactions, reverse index, identity and saving do (tried 2027-01-01).

## Time

**Decided (2027-01-01).**

- Time is counted in whole **quanta**. The length of one is selectable; 1 ps is assumed for electronic logic.
- A signal's propagation delay is worked out forward from the current quantum and queued as a future event. Nothing is fast enough to affect its own quantum, so there is no feedback within one.
- System clocks are multiples of the quantum. Their delivery has propagation skew like any other signal.

Each quantum has two stages, never mixed:

1. **Deliver.** Every signal due is written to the inputs it goes to, and the nodes to wake are noted. No node code runs.
2. **Wake.** Each noted node runs once, from its sampling point. It reads its inputs, changes its own state, and queues outputs at least one quantum ahead. It never writes an input.

So the order of work within a stage cannot change the result, and feedback needs no special case.

Proposed:

- Parts give delays in real units. They become quanta when a simulation is built, and the quantum appears nowhere else. A delay under one quantum, and a clock period that is not a whole number of them, are reported.
- An output has a delay for going high and one for going low. What it sends later holds: anything it had due at that quantum or after is cancelled. So a pulse goes through however short it is, unless its edges change places on the way. This is VHDL's transport delay, and random circuits are checked against GHDL.
- A wire's delay is its own, for each input it goes to.
- A node waiting at a sampling point keeps no stack: only which point, and its own fields.
- Nodes waiting at the same point are run together, from one list for each.

## Ideal first, then physical effects

**Decided (2027-01-01).** The base is an ideal simulation with propagation delay. Modifiers that simulate physical effects may be added, among them small random variation in propagation time.

Proposed: a modifier acts only when a signal is sent.

| Kind | Examples |
|---|---|
| Fixed | spread between parts, load, length of wire |
| Shared by a chip, slow | temperature, supply voltage |
| For each event | noise, clock jitter |
| Pulses | a gate swallowing a pulse too short for it |

Factors multiply, then offsets add, then the sum is rounded once, to no less than one quantum. What is random comes from a seed, the signal and the quantum it is sent in, so a run can be repeated, and is the same whether or not what went before was computed. With every modifier at zero the run is exactly the ideal one.

### Failures

**Decided (2027-01-02).** A failure of a sort that may occur in the real world is a success of the simulation. It happens as it would on a board, and what follows from it is simulated too. Judging a design against guaranteed limits is another matter, and for the design rule check.

So **unknown** is for what the simulation has nothing to tell from, and not for what goes wrong. It still says unknown in places where a board would have a level, which are to be replaced. Proposed for each:

- *Data that changes as the clock does:* a flip-flop takes the old or the new, and now and then is late to settle. Now it takes what is there in that quantum, and is never late.
- *Two outputs against each other:* the one that drives harder has its way, which for LS is mostly the one that drives low.
- *A net that nothing drives* keeps its level for a while by its charge, and then goes where leakage takes it.
- *A resistor too large* for the LS inputs on its net gives a voltage, and that is high or low to each.
- *At power-on* each flip-flop and latch has some level, by a seed, so that a run can be had again.

### Latches and rings

**Decided (2027-01-01).** Both kinds of latch are valid: one made of gates that takes time to stabilize, and a direct one. A ring of inverters must work with no other timing element.

Trials of 2027-01-01, in throwaway code:

- Two cross-coupled NORs released in the same quantum never settle with equal fixed delays. With random variation they do: within a few gate delays if gates swallow short pulses, and after up to thousands if they do not.
- Five inverters started at the same level oscillate five times too fast with equal delays. Random variation with short pulses swallowed brings the ring to its proper period, twice the sum of its delays.

## Wires

Proposed. A wire combines what its drivers give, the stronger over the weaker: driven, weak (a pull-up), held (charge only), none. Two drivers that disagree make it unknown, and are reported by name. "Unstable" is a mark beside the state: about to change, its value not to be relied on.

- A wire released keeps its charge and moves to where its resistors and inputs take it. The times it leaves one level and reaches the other are worked out on release, for each kind of input.
- An LS input gives current that whoever drives it low must take. Load, levels and where an undriven wire rests are worked out when the simulation is built, not while it runs.

### Logical gates and behavioural ones

**Decided (2027-01-01).** In the simplest model gates are logical, not behavioural, as in most simulators of digital logic. Such a gate drives its output to 0, to 1, or not at all (nc). A 0 is always low to a receiver, and a 1 always high.

Proposed: each model adds to the one before, and a design may mix them. The logical one is built (`src/logic`).

| Model | A gate has | A net between |
|---|---|---|
| Logical, the default | a function and a delay | 0, 1 or nc |
| Behavioural | a logic family too: input and output stages | the eight states |
| Behavioural, with voltage | the same | a voltage |

A logical gate has no family. Its 0 and 1 are low and high to behavioural receivers too. Its delay is its own, else the design's, else one quantum.

Several logical outputs may share a net: it is 0 or 1 if all that drive it agree, and nc if none does. **Unknown** is not something a gate drives, but what the simulation says where it cannot tell 0 from 1: before a level was ever set, where outputs disagree, which is reported with their names, at an input whose net is nc, and at whatever follows from these.

In the quantum where one output lets go and another takes over, receivers see only what the net is after both.

### Pull-ups and pull-downs

**Decided (2027-01-01).** There are logical ones and behavioural ones. Up and down on one net, a voltage divider, is permitted on a behavioural net and flagged on a logical one.

Proposed:

- **Logical:** a net that nothing drives is 1 with a pull-up and 0 with a pull-down, and not nc. Anything that drives wins. It takes over in the quantum the last output lets go, or after a delay of its own if it has one (not built). Outputs that only ever drive 0 or nothing, with a pull-up, make a wired AND.
- **Pins that are input and output** (**decided 2027-01-01**): the part has *configurations*, and its pins swap roles as it goes from one to another.
  - *In the part's type:* such a pin has the role `io`, and each configuration says by pin ID which of them are inputs and which outputs. Any others are neither. A 74x245 has three: A to B, B to A, isolation.
  - *In the simulation:* a configuration is a sampling point. It says which inputs can wake the node, so what a chip drives itself does not wake it. All inputs are kept up to date in each, so that one it swaps to needs nothing fetched. `Design.configurationOf` says which a part is in, for a diagram to show the direction.
  - *The turn itself:* the configuration changes at once, and the pins follow after their delays. What enables an output and what goes through the line are each on their way, and meet at the pin. So for as long as the chip still lets go of one side, it hears both: a level can still come through. Outputs begin no sooner than they are enabled, and a turn that is taken back before the output had let go leaves it driving.
  - *Checked* against a 245 in VHDL that is built the other way, of a delayed line and a delayed enable. *Limit:* of three changes of OE or DIR within one turn, a level that comes through meanwhile may be shown late.
  - *Time to let go:* data sheets measure it to where the voltage has moved by a tenth with a load on it. Here the output drives until then, and is gone after.
- **Shortest and longest delays** (**decided 2027-01-01**) beside the typical. For a family they are of the data sheet: the longest over the temperatures of the 74 series, at 4.5 V and 50 pF for HC. Sheets of LS have it at 5 V and 25 °C only, with 15 or 45 pF, so a warm part or a longer wire may take longer. A netlist gives them to a gate as `min=` and `max=`.
  - `timing min`, `typ` or `max` says which the simulation runs with, for the whole design or for a part. All ways through a part go together, so this adds no spread between its outputs.
  - *Sheets without a shortest delay,* which is all so far: a quarter of the typical is taken, and whoever is told of a worst case that rests on it is told that too. It is what an engineer of TI advises [for a part without one](https://e2e.ti.com/support/interface-group/interface/f/interface-forum/544051/am26lv32-propagation-delay) where too short a delay would do harm. It is no guarantee.
- **Turnaround** of a net with several outputs is measured as it runs: the shortest time that nothing drove it between one output and the next, and the longest that two did at once, with which and when (`Design.tellTurns`). Two that agree are no conflict, but still an overlap. Weak outputs do not count, nor does the time at the beginning when it is not known who drives.
  - **A limit for a net** (**decided 2027-01-01**): `gap=5ns` is how long nothing is to drive it between one output and the next. It is judged at the worst, not as simulated: the one output as late to let go as it may be, and the other as early to drive. What broke it is told with the turn that came closest, while it runs.
  - *What the worst leaves out:* only the two outputs' own delays are taken at their extremes. That a decoder before one of them may be slow as well is not counted, as the same decoder may be before both. To see that, simulate with `timing=` on the parts it is about.
  - *Separate times* to go high and low, to drive high and low, and to let go of high and low, where a sheet has them, as those of LS do (built).
  - **Later a design rule check** (**decided 2027-01-01**): such limits are to be part of one.
- **Active pulls** (**decided 2027-01-01** that they are to be considered). Few simulators have them, as far as we know, though VHDL's weak levels allow for them. What they have in common is that the pull changes while time runs. So a pull is an output that is *weak*: its level counts only where no other output drives, it is in conflict with none, and two weak ones that disagree leave the net unknown. Built:
  - *Switched* (`pull`): by a signal, as the port pins of many controllers have it. It may also change between up and down.
  - *Bus hold* (`keeper`, and `.hold` for an input with one inside): a weak output that follows its own net a quantum later, and so keeps its last level when the last driver lets go. A pulse shorter than that does not turn it.
  - *With a strong pulse,* not built: some outputs drive high for a moment and then leave it to a weak pull, as the ports of the 8051 do for two clocks, and the accelerators for I2C. That needs no more of a net: it is an output that drives and lets go, beside a weak one. Another output that drives low in that moment is a true conflict, and is told of.
  - *On a behavioural net* each is a voltage behind a resistance that changes, or a current, and the keeper has thresholds.
- **Behavioural:** a resistor with a value. It is weak and not absent: against the net's capacitance it takes time, by the net's RC, and it adds to what an output that drives low must sink. With voltages on the net nothing is added to this.
- **One netlist for both.** A resistor from a net to a supply is a pull toward it: on a logical net only the direction counts, on a behavioural one the value too. `net SDA U1.3 U2.5 pull=up` is a logical one without a part.
- **A divider on a behavioural net** has one voltage and one resistance, worked out when the simulation is built. Undriven, each input reads that voltage by its own family: 220 ohm up and 330 down from 5 V give 3.0 V behind 132 ohm, high for LS and HCT and not surely so for HC, which needs 3.5 V at 5 V. An output that drives has to work against both.
- **On a logical net** it is flagged where it stands in the netlist, and the design still runs: outputs that drive win as always, and undriven the net is unknown.
- A resistor between two nets that are no supply has no logical meaning, and is reported there.

### Logic families

**Decided (2027-01-01).** Behavioural gates must behave toward other logic families as real ones do.

Proposed:

- **A part is a function in a family.** 74LS138 and 74HC138 share their logic. The family gives the input stage, the output stage and, where nothing better is known, the delays. A loose gate given a family is behavioural; without one it is logical.
- **The family stays at the pins.** A component compiled whole keeps its input and output stages; only what is between them becomes equations.
- **Pairs are judged when a simulation is built.** A net's state does not tell an LS high from an HC one, but what may drive a net is known. For each output and input on it, its levels are held against what the input needs, and the currents of all inputs against what the output can take.

| From | To | Guaranteed at 4.5 V | |
|---|---|---|---|
| LS high, 2.7 V | HC, needs 3.15 V | no | typically works: 3.4 V, and the input switches near half the supply |
| LS high, 2.7 V | HCT, needs 2 V | yes | what HCT is for |
| LS low, 8 mA | LS, 0.4 mA each | yes | 20 inputs |
| HC low, 4 mA | LS, 0.4 mA each | yes | 10 inputs |

- **What typically works is simulated as working, and reported as not guaranteed.** When checking a design against guaranteed limits it reads as unknown instead. A pull-up on the net changes the judgement, and the time it takes to rise.
- **An input nothing drives** is read as its family reads it: high for LS, unknown for HC and HCT.
- **Inputs of LS drive their net, lightly** (**decided 2027-01-01**, built). Such an input sources 0.2 to 0.8 mA into a net that is low, and by its own brings an open net to some 1.4 V. So a net has a third strength below that of pulls, `light`:
  - *Any output or pull wins,* weak ones too. Nothing is in conflict with it.
  - *Each input reads it by its family:* high for LS, unknown for the others on the net. One net is then two things at once, as on a board.
  - *A resistor to ground* has to take the current of all LS inputs on its net. Above 0.8 V across it the net is unknown while nothing else drives it, and that is told: 2 kohm is the most for one input of 0.4 mA. It is the one place where a resistor's value counts on a logical net.
  - *Not built:* whether an output can take the current of all inputs on its net, and whether the high of LS is enough for HC.
- With voltages on a net none of these rules are needed: they come out of the same stages.

### Voltage on a wire

**Decided (2027-01-01).** There is to be a mode where a net between components has a voltage and not one of the eight states. Each gate's input stage determines when it triggers. An input may be a Schmitt trigger, for hysteresis.

Proposed:

- **No steps of time.** All that drives or loads a net is a voltage behind a resistance: outputs in each of their states, pull-ups, the current of an LS input. With the net's capacitance that gives one voltage it goes to and one time constant, so its course is an exponential until something on it changes. An event is such a change.
- **The input stage** works out when that course crosses its threshold, and the crossing is queued as its event, cancelled if the course changes first. Inputs on one net with unlike thresholds trigger at unlike times. Behind the stage all is as before: a level and a possible edge.
- **Three stages:** one threshold; a Schmitt trigger, with one for going up and a lower one for going down; and the limits that data sheets guarantee, between which the level is unknown, to check a design rather than to run it. A plain edge through those limits would be an unsure edge at every clock.
- **An edge too slow** for an input that is not a Schmitt trigger is reported, by the longest the data sheet allows. With noise on, it may trigger more than once.
- **The eight states come out of it:** weak is a large resistance, held is none, and two outputs against each other meet in the middle.
- **Delay is not counted twice.** Data sheets measure with a load, 50 pF for HC, so what charging that takes is taken off the part's own delay, and charging the net's real load is added by the net. 0.042 ns for each pF, as for the 74HC04, is an output of some 60 ohm.
- **Net by net.** A net has states or a voltage; a part does not know which.
- Left out: reflections, ringing, crosstalk and what a chip's outputs do to its own supply.
- To test it: an oscillator of one Schmitt inverter, a resistor and a capacitor, whose period can be worked out, and ngspice.

## Input

**Decided (2027-01-01).** A netlist format to begin with, and GravenScript (Castle) for typical code sections. Where it makes sense, trees may be given to Castle directly without text.

**Decided (2027-01-01).** That is done by using Castle's IR directly, from Gatewise. Nothing is added to Castle for it: no interface made for us, and only features that Castle itself has a use for.

Trial of 2027-01-01, with Castle's files as they are: a root file of our own beside a copy of `src/castle` that the build makes gives `ir.zig` (the trees and `Make`, which builds them), `optimize.zig` and `wasm.zig`. The equations of a 74HC138, made as trees, became a module of 139 bytes that gave all 64 rows of its table, in the host's memory. Built for the browser without the parser this is 109 KB, 39 KB compressed, and the module was made and ready in 8 ms. The IR is not documented, so what we rely on is pinned by Castle's commit and by tests here.

**Decided (2027-01-01).** If we can gain from SIMD, general support for `v128` goes into Castle. asc has it and Castle does not yet, so it is Castle's own matter. It is part of the plan, for later: once comparing circuits over many inputs, as the search for mappings does, needs the speed. Until then `i64` is used.

Where there is a gain, by trials of 2027-01-01 in Node's engine:

- **In the event loop, hardly any.** Logic and sampling are a tenth of its time, and in the clocked circuit about one node wakes in a quantum: there is nothing to put side by side.
- **In trying many inputs at once, twice.** With a bit for each pattern, a two-input gate takes 1.0 ns for a word of 64 patterns and the same for a `v128` of 128. This is how to compare a compiled component with its gates, or a mapping with its design, where time does not matter. `i64` gives most of it, and needs nothing new.

The format is in [netlist.md](netlist.md); it may still change. It has parts and nets, not yet blocks or mappings.

## The design as objects

**Decided (2027-01-01).** The design is made of GOM objects (gom4z); the simulation is not, and stays flat arrays made from the design. Style attributes and display positions can be attached to gates, nets and components.

Built in `src/design`: the classes, a document of them changed in transactions, the import of a netlist, styles, and `Live`. Not yet: saving, identity, blocks made by the designer, the units of a chip, a simulation made from the objects and not the netlist, and drawing. `Resistor` and `Capacitor` are components too.

| Class | Extends | Has |
|---|---|---|
| `Element` | | a name; an identity that outlives renaming and saving |
| `Component` | `Element` | its type, and the block it is in |
| `Gate`, `Chip` | `Component` | a gate its delays and level at first; a chip a delay while it is in no family, and then its family's |
| `Block` | `Component` | what is inside it, such as a latch made of gates |
| `Net` | `Element` | its supply, pull, wire length, and what drives it from outside |
| `Pin` | | its component, which of its pins it is, by ID, and the net it is on |
| `Sheet` | | a drawing: its name and its own style |
| `Shown` | | an element, the sheet it is on, and a style |
| `Placed` | `Shown` | a component's place on the grid, turned or mirrored; which unit of the chip |
| `Wired` | `Shown` | a net's lines and the places of its labels |
| `Style` | | a name, a style it is based on, and attributes, each of which may be left out |

- **A pin has an ID that stays** (**decided 2027-01-01**), besides its number and its names.
  - *The type gives it,* in `src/parts`, once and for good. Names may be added or corrected, and the number is the package's: the same chip in another package may have it elsewhere. Neither touches a design that has the ID.
  - *Names and numbers are for finding it,* when a netlist is read or someone types one. The name it was last called by is kept to show.
  - *It is inherited, and never repeated.* **Decided (2027-01-01):** a component defined without a logic family is the prototype of its specializations in each family. The 161 is defined once, as `74x161`, with its pins and what it does; `74HC161` inherits both and adds how long it takes. So there is one CLK of the 161, and not one in each family with the same number.
  - *A part may change its type and keep its nets* where both types have their pins from one definition (`Type.sharesPins`): when a family is chosen, or another. Two equal IDs of different definitions mean nothing to each other.
  - *Gates are the same,* as proposed: one definition of `Y` and `A` to `H`, of which each gate has the first few. A `nand2` changed for a `nor3` keeps its nets.
  - *Proposed for later:* a family adds the stages at its pins as it adds its times; a chip's units, such as the four gates of a 74x00, inherit from the gate; and a block made by the designer may be a prototype too.
  - *Proposed for blocks:* the block gives its pins their IDs as they are made, and does not use one again. They hold through a renaming, and tell which pin of the function is which net among the gates when it is made transparent.
- **A pin may pass** (**decided 2027-01-01**): a passive one may have a conductor, and then joins the net on it to those on the others of that conductor. Any type may have such pins; they are not a kind of part.
  - *The nets remain two in the design,* each with its name, its lines and its look, and are one in the simulation: a single output, with the drivers, pulls and supply of all. It cannot be a gate without a delay, as nothing acts within its own quantum, and has no direction.
  - *Later:* with voltages it may have a resistance, and with wire lengths it adds its own. A switch that opens, or a gate that passes both ways while enabled, such as a 74CBT, is not passive: what it joins changes while time runs.
- **A pin has one role** (**decided 2027-01-01**): input, output, power, ground, passive, or not connected. Each is to be seen in a diagram.
- **A pin may have a pull inside** (**decided 2027-01-01**), up or down. It is no tag, as it acts in the simulation: as the level of an input on no net, and otherwise as the net's pull. Against a pull the other way outside, a logical net is unknown and told of, as with any two.
- **A pin has tags** (**decided 2027-01-01**) for what a diagram is worth showing at it: clock, active low, Schmitt input, three-state, open drain. They stand in the definition and are inherited with the pin.
  - *They change nothing in a simulation.* The part itself does as they say, and the tests see to that where it can be seen from outside.
  - *How each is drawn* is the diagram's: the usual wedge for a clock, a circle or a bar over the name for active low, circle and wedge for a falling edge, the hysteresis loop for a Schmitt input, the triangle for three-state.
  - *The circle of a nand is no tag.* It belongs to the shape of the gate, as `Y` is one pin that all gates share.
  - *Proposed for blocks:* the designer tags their pins.
- **A type may add to pins it inherits** (**decided 2027-01-01**): tags, or a pull, but it cannot change their ID or role. A 74x14 is a 74x04 with Schmitt inputs, and takes its place with the nets as they are.
- **Looks are attached, and not part of what they are attached to.** `Shown` refers to the element; the element does not know of it, and the reverse index finds all there are. So an element may be drawn on several sheets or on none, a design read from a netlist has no looks until it is drawn, and a change of looks alone never touches the simulation.
- **A chip may have several places on one sheet,** as the four gates of a 74HC00 are drawn apart. A net has no one place, but lines and labels.
- **An attribute left out** is looked for in the style it is based on, then the sheet's, then the theme's. Attributes are fields with types (colour, line width, dash, fill, text size, hidden), and not names with values, so that a mistake is found and a property panel knows what to offer.
- **What a simulation shows**, levels and changes, is drawn over the style and is not in it. **Decided (2027-01-01):** changes of its state must be able to be seen at the objects.
- **Undo is not gom4z's.** A transaction there says when a change is whole and what it changed, and has no way back, as decided there. It is the first candidate for the toolkit below.
- The netlist is a way in and out. What makes a simulation of a netlist now will make it of the objects.

**`Live`** is what ties a running simulation to what is drawn. Given a sheet and the area in view, it has for each look there the outputs it shows: a net's level, or those of a component's pins. It has the level and how often it changed since it was last drawn, so that a pulse shorter than a frame is not missed.

- It asks and is not told. The simulation counts each output's changes anyway, and to compare the counts in view takes 1 µs for 525 gates and 32 µs for 30,000. So the event loop does nothing for it, and there is no queue to fill. This is in place of the queue written of under "A view of it", and filters by place as that was to: what is out of view is never asked for, and no reason to draw.
- To move the view over a sheet of 30,000 gates takes 2 to 4 ms (`zig build bench-live`). To make that many into objects takes 0.8 s and to place them 0.4 s, most likely because the reverse index is made again for each reference set; not looked into yet.

A trial with such classes (build, attach, find, save, read back) works in the browser: 93 KB compressed with all of gom4z it uses, and no imports.

## Shared with Graven

**Decided (2027-01-01).** The frameworks that Gatewise and Graven have in common are to be identified, and may be taken out into a toolkit for applications in Zig.

A first list, from Graven 0.4.0. All of it is a proposal:

| | Graven has | Gatewise has |
|---|---|---|
| Actions, key modes, keymaps | `apps/gui/actions.zig`, generic over the key, and `lib/keys` | a few keys in `app/view.zig` |
| Undo | `lib/layout/history.zig`: a log of actions, replayed from a checkpoint; tied to its `Model` | nothing yet |
| Fonts, shaping, outlines | `lib/font`, over HarfBuzz | `src/font`, over the same HarfBuzz, with outlines for the GPU and no C library |
| Drawing list for the GPU | DVUI's | `src/draw`, WebGPU and WebGL2 |
| Reactive interface elements | DVUI, to be replaced | to be written |
| Views, splits, tabs, tiles | `lib/ui`, with no window behind it | nothing yet |
| Colours as written and named | `lib/colour` | `draw.Color` |
| Styles based on styles | in `lib/layout`, for text, strokes and fills | `Style` above |
| Work off the event thread | `lib/jobs`, threads | pieces between frames, as a page has no threads |
| Settings, system folders | `lib/config`, `lib/platform` | nothing yet |

- **What is shared has two users first.** A piece is taken out when Gatewise needs it, and both then use the one piece. Nothing is designed for a third.
- **It builds for the browser,** so what starts threads or reads files is a part of its own that a page leaves out.
- **It depends on gom4z and on neither application.** gom4z stays what it is, a model of objects.
- **Until then nothing here depends on Graven,** and what may be shared is a library of its own under `src/`, as it is now.

## Mapping gates to ICs

Proposed: the mapping is a part of the design of its own, beside the gates and the ICs, and a gate design may have several. Each entry is unmapped, unchecked, matching, differing (with an example) or stale. The gate design is the reference.

**Decided (2027-01-01).** The goal of a search for mappings: the fewest chips under a speed limit, from a list of approved ICs.

Spare gates are shared across a board, so the fewest chips for each block need not be the fewest for all. A search keeps several candidates for each block and packs what is left over together.

An agent may choose and simulate mappings over MCP. Whether one matches is for Gatewise to say, not the agent.

## What an input keeps

**Decided (2027-01-01).** An input does not keep the wire's state, of which there are eight, but what the node samples of it, and whether its change may have been an edge. A gate that would not change is not woken; for one that is, sampling and logic must be very fast.

- A node's inputs are bits in a few words (`src/sim/pins.zig`), 32 inputs at most. Delivery changes a bit, and decides there and then whether the node wakes.
- A sampling point is what wakes a node, and the program it then runs. What wakes it is a set of inputs that matter when they rise and one of those that matter when they fall, so that a flip-flop sleeps through its data and the other edge of its clock.
- While an input holds a gate, as a low one does a NAND, no other input wakes it.
- To or from an unknown level there may have been an edge: the program is told that it is not sure.

## Modes of computation

**Decided (2027-01-01).** There are two:

1. **Forward, the full tree.** Every event goes on to all it reaches. This is what is built.
2. **Triggered.** What leads only to an output that is latched or not driven is not computed. A change in that output's state activates, backward, the path from the output to its sources, and that starts forward propagation along it. Only that path is active. Where a net on it also goes to nodes off the path, the first of those has its inputs updated, and it goes no further.

Proposed, for the second:

- **One engine.** Both modes deliver and wake in the same way. In the second a node also has to be active to wake; in the first all are, always. Delivery writes the input of every node a net goes to, active or not. The first is what the second is tested against: at every output that is wanted, each change must be the same.
- **What triggers.** A latch that opens, a tri-state output that is enabled, a clock edge at a flip-flop, an output that comes into view or is watched.
- **Backward** it goes through gates until it meets what has state, a port, or a net that is active already: the input there is up to date, as it was written all along. So paths that share a net build on each other. A gate held by one input need not have the others activated until the hold ends. What has state always runs: a flip-flop must take every edge. Loops with no gate that closes them always run too, as activation would have no place to begin.
- **Forward** it begins where backward ended. In a real circuit the levels would have been on their way all along, so the path begins in the past: as long ago as its longest way through takes, from a short history of the signals it begins with. It is at the present when that stretch is done, with what is still on its way queued. Where the trigger is known ahead, as the edge of a steady clock is, it can be activated that much earlier, and needs no past.
- **A short cut.** If the signals it begins with have been still for that long, its levels follow from them with no events.
- **At rest again.** A node counts the active paths it is on. When the last one's trigger ends it is no longer active: its inputs are still written by nets that are, and it sends nothing on.
- Setup and hold are checked as it arrives: when the data last changed comes with its level.

Trial of 2027-01-01, in throwaway code, of the short cut alone: the clocked circuit below, each flip-flop calling for its data at each edge. All flip-flops were as in the simulation for 60 cycles. It took 7 µs for each cycle and not 34 with 1,000 nodes, 111 and not 304 with 10,000, 1.1 ms and not 2.8 with 100,000. Nearly every node is on an active path there in every cycle, so it says nothing of what is gained by those that are not.

## Components compiled whole

**Decided (2027-01-01).** Gates inside a component that need not be seen may be compiled into a behavioural model of it: a logic equation for each output, and the delay from each input to each output worked out beforehand, with common factors shared where that helps. Time is treated pin to pin by default, and by every path on request.

Proposed:

- **What has state divides it.** An equation goes from inputs and registers to outputs and to what the registers take next.
- **It is a node like any other.** An input's delay is divided between its wire and the output, so the engine needs nothing new. Outputs with unlike delays are nodes of their own.
- **The two ways to treat time:**
  - *Pin to pin.* One delay for each input and output, rising and falling, as data sheets give them. Where the ways through differ, the output is marked unstable from the shortest to the longest if it might have changed in between, without the pulses themselves.
  - *Every path.* An input that reaches an output by several ways stands in the equation once for each delay. Where each gate rises and falls in the same time, this gives exactly what the gates give, short pulses too. Where it does not, a pulse is stretched or lost on its way, which no sum of delays tells.
- **Factors** are shared between equations where they want the same inputs at the same moment. With every path kept apart there are fewer such.
- **Setup and hold at the pins** follow from the same delays: those to a register's data against those to its clock.
- **Triggered mode** learns from the equation what each output wants, and when: nothing while it is not driven.
- The equations are trees already, and are made as Castle's IR, not as text. Parts written by hand are GravenScript.
- The gates are what the model is tested against.

### Transparent and opaque

**Decided (2027-01-01).** A component can be selected and made transparent, and opaque again. Opaque, it is simulated as its compiled function; transparent, as its gates. Changing it compiles the one into the other.

Proposed:

- **The gates are the source,** and the function is always compiled from them. So nothing is decompiled: to make a component transparent is to take the gates it was compiled from.
- **It is the design's to say,** a field of `Component`, as the simulation is made by it. Which gates are then drawn is a matter of looks: a transparent component shows its block's sheet in place of its box.
- **Only that component is made again.** The rest of the simulation keeps its levels, its queue and its time.
- **While a simulation runs, it is changed between quanta:**
  - *To gates.* The registers and the levels held by feedback go over by name, and the other levels inside follow from them and the inputs.
  - *To a function.* The same the other way.
  - *What is on its way inside* has no counterpart on the other side. The change therefore waits for a quantum in which nothing is. Where there is none, as in a ring oscillator, it goes back to a kept state and runs up to now, which has the same result every time.
- **What does not compile stays transparent,** and says why: a feedback loop without a register or a latch that is known as one.
- **The two are to agree at the pins,** as the section above has it: exactly with every path, and with pin to pin in all but short pulses. Making a component transparent is then also how its function is checked.
- **A chip from a data sheet needs gates of its own first.** `src/parts` has only functions, and the delays there are from pin to pin. The logic diagram in the data sheet gives the gates but not their delays, so these have to be divided over the gates such that each way from pin to pin adds up, where that can be done.

### Chips modelled by hand

Three chips are modelled by hand in this way (`src/parts`), to learn what a compiler has to make: 74HC138, 74HC161, 74HC574. From them:

- An output needs a delay for each cause, and not only one of its own: in the 161 CLR reaches Q in 21 ns and CLK in 25.
- A pin may go to two nodes, and two nodes may share a path: ENT of the 161 goes to the counter and to the gate before RCO.
- **With one typical delay for all outputs of a part, they change in the same quantum,** so a decoder behind a counter shows no glitch, although a real one may. Data sheets do not say how far apart they are. **Decided (2027-01-01):** glitches are the nature of such circuits, and nothing is done about this yet: no mark for what may be unstable, and no spread between outputs. A late line can be put into the netlist.
- 574: what is clocked in less than 2 ns before OE goes low is shown from the start, as CLK takes 28 ns to Q and OE 26.
- Setup, hold and the width of pulses are not checked yet.

## Speed

**Decided (2027-01-01).** Speed is one of the things that set Gatewise apart, as other simulators pay it little attention.

Proposed: what is claimed is measured, against named simulators in named versions, on the same real designs with the same results, and can be run by anyone.

**Against GHDL 4.1.0,** `zig build computer`, 2027-01-01, on a 2.1 GHz Xeon, natively and one thread each. The design is a small computer that runs a program over a shared bus (`bench/computer.zig`), once with nine chips and 97 gates, and once as 483 gates with its flip-flops made of NANDs. Both simulators have every net change at the same picosecond to the same level. Of several runs the best counts; starting up does not.

| For each cycle of its 1 MHz clock | Changes | Gatewise | GHDL, LLVM | GHDL, mcode |
|---|---|---|---|---|
| With chips | 39 | 4.3 us | 31 us | 59 us |
| All gates | 162 | 12 us | 207 us | 274 us |
| 20 of them, with chips | 745 | 45 us | 730 us | 860 us |
| 20 of them, all gates | 3,080 | 152 us | 9,000 us | 15,400 us |

So 7 to 18 times as fast for one, and more for 20. The 20 have clocks in step, and so share their quanta, which suits Gatewise. The figures for 20 are from short runs. Gatewise alone varies by half from run to run on this machine. GHDL has nine levels where Gatewise has four, and does far more than gates. Icarus Verilog, Digital and Logisim-evolution are still to be compared. This design has none of the unused gates of the clocked circuit below.

`zig build bench`, one thread, 1 ps, 2027-01-01. The clocked circuit has a flip-flop in each eight nodes, gates up to ten deep, wires with delays, and a 1 MHz clock.

| | 1,000 nodes | 10,000 | 100,000 |
|---|---|---|---|
| Rings, all switching: a change | 60-70 ns | 60-70 ns | 140 ns |
| Clocked: a change | 155 ns | 160 ns | 240 ns |
| Clocked: slower than real | 37 times | 320 times | 3,200 times |

In the clocked circuit 3.1 inputs are reached for each change, and 1.5 nodes woken. Of some 500 instructions for a change, sampling and logic are about a tenth.

The queue is a timing wheel, a list for each of the next 32,768 quanta and a bit for each that has any, and a heap for what is further off. The loop goes from one quantum with something due to the next, never through the empty ones. Timed by itself (2027-01-01), for each event, about as fast in Wasm:

| Waiting | 1,000 | 10,000 | 100,000 |
|---|---|---|---|
| Insert, within 32 ns | 7 ns | 9 ns | 30 ns |
| Remove, with finding its quantum | 11 ns | 10 ns | 25 ns |
| Cancel | 1 ns | 2 ns | 4 ns |
| Insert, further off: into the heap | 11 ns | 19 ns | 33 ns |
| Remove, through the heap | 55 ns | 93 ns | 144 ns |

Those are of many of a kind in a row. In and out by turns, as in the loop, takes 12 to 16 ns with 100 to 10,000 waiting. At 1.7 events for a change that is some 25 of its 160 ns: a part, and not most of it. Where the rest goes is not measured yet.

Tried in the whole simulation:

- **A wheel of 32 ns and not 16:** with delays as those of chips, 12 to 32 ns, 160 ns and not 200; as before with those of gates. Taken.
- **One more level of bits over the quanta in use:** no difference.
- **Slots of 4 to 256 quanta, each a sorted list,** so that the heap is hardly needed: no faster with 1,000 nodes, up to three times slower with 100,000.
- **Unrolled loops,** over quanta and over the inputs of a wire: no faster. A whole quantum with one change that goes nowhere takes 18 ns, 11 of them to remove the event.

So the queue has little left to give. Fewer events save all that goes with them: components compiled whole, and paths that are not active.

**Decided (2027-01-01).** Changes of algorithm come first. How data lies in memory is for later: nodes and wires that are used together may be far apart, which a large design may feel.

Of the changes in the clocked circuit, with 1,000 to 100,000 nodes alike:

| | |
|---|---|
| Flip-flops and the clock | 11% |
| Gates with one used gate after them, which can be put into it | 12% |
| Other gates that lead to a flip-flop | 18-23% |
| Gates that lead to no flip-flop | 52-59% |

**The last are an accident of a random circuit,** which real designs do not have. They cost the forward mode more than half its work and the triggered one nothing, so this circuit flatters the triggered mode, and the trial above with it. Speed has to be judged by a real design too.

For a component compiled whole, an input's change works out the equations at once and sends the output after the delay from that input: no event for anything inside, nor for the input's delay. That is how the 161 treats CLR and CLK.

## Changing a simulation that runs

**Decided (2027-01-01).** Simulations are compiled, and changing a limited part should not mean compiling all of it again.

Proposed: each kind of node is a module of its own, put in place between quanta. Wiring and delays are data and need no compiling.

## A view of it

**Decided (2027-01-01).** In time, a CAD application for the design, mostly an app over WebGPU and not a traditional one of HTML, CSS and JavaScript. A component may show that its output changed, and the state. Changes are filtered into a queue for the UI. The filter is by place too: what changes off screen does not force a redraw.

Proposed: the app is Zig, in Wasm like the simulation.

**Decided (2027-01-01).** The interface library is our own, its elements reactive and not redrawn each frame as an immediate-mode library's are. It is to be brought to Graven afterwards, in place of DVUI.

**Decided (2027-01-01).** The canvas that shows the design and its simulation is immediate mode.

Proposed:

- The canvas is one element among the reactive ones. It draws what is in view afresh, but only in a frame where the view or something in it changed.
- Each output has a mark for every view it is seen in, and one for the reactive elements that watch it. A change of an output with no mark is not queued; any other is, once a frame, and the marks say which views to draw.
- What is in view is looked up by place when the view moves or the design is edited, not when an output changes. A net is where its wires are, so one that crosses the view counts although its parts are outside.
- A drawn output is read straight from the simulation, in its newest state. Each also counts its changes, so that a pulse shorter than a frame still shows. The count is only good while the output is marked: unseen, its changes may not have been computed. What comes into view is called for, and does not show as changed for what it did before.
- Both draw through one list of drawing commands.
- Lines of text, carets and editing are the interface library's own.

**Decided (2027-01-01).** HarfBuzz for text, and waveforms as the first view.

Built so far:

- `src/font` is a thin layer over HarfBuzz: it shapes a run of text, and encodes outlines for the GPU (`hb-gpu`, new in HarfBuzz 14). Its shader works out from the curves how much of each pixel a glyph covers, so text is sharp at any size, and there are no pictures of glyphs to keep. What HarfBuzz asks of a C library is in `src/font/libc.zig`, so that the Wasm imports nothing.
- `src/draw` is the one list of drawing commands: rectangles and glyphs in order, drawn in one call.
- `src/wave` records the outputs on show, a quantum at a time, and draws them. Changes too close to be told apart are one solid piece, so that a pulse of a picosecond shows however far one is zoomed out, and a frame costs by its pixels and not by the changes in it: 0.4 to 1.1 ms of Wasm for twelve rows in 2,400 by 1,000 pixels, from 8 us to 20 ms in view.
- `app/view.zig` simulates as far as the view looks, a little between frames: 20 ms of the computer in a quarter of a second. At that it stops, or after 16 million changes, as every change is kept.
- `app/shown.zig` opens a netlist, whatever is wrong with it, and `app/panel.zig` lists its mistakes and its nets. What is not shown is not recorded, so to show one more net is to simulate again from the beginning, which takes less than to record all. The panel is immediate mode too, until the interface library is there.
- A netlist says itself what its inputs are driven to (`drive`) and what to look at first (`show`). Proposed: they may move to a file of their own once a design has more than one test.
- `app/page.js` has the canvas, the pointer and the clock, and decides nothing. `app/webgpu.js` draws the list, and `app/webgl2.js` does where there is no WebGPU.

**Decided (2027-01-01).** WebGL2 where a browser has no WebGPU, as Chrome on Linux with AMD graphics has not without a flag. Both draw the same list, with HarfBuzz's shader in two languages; WebGL2 reads the outlines from a texture, as it has no storage buffers. WebGPU that is only a program, with no GPU, gives way to WebGL2 too. `scripts/same-picture.js` holds the two together: of two million pixels some tens differ, at the edges of glyphs, by rounding. What only WebGPU can do, such as computing on the GPU, must not be needed to draw.

Libraries for text, built for Wasm and tried in Node (2027-01-01), Liberation Sans:

| | Compressed | A label of 7 characters | 1,000 characters |
|---|---|---|---|
| HarfBuzz 15.1, C++ built by Zig; shapes, outlines | 254 KB, 195 KB cut down | 1 us | 56 us |
| HarfRust 0.12 and skrifa, Rust; the same | 291 KB | 5 us | 64 us |
| cosmic-text 0.19, Rust; lays out lines too, no images | 309 KB | 4 us | 444 us |
| cosmic-text with images of glyphs | 526 KB | | |

HarfRust was given no plan to use again, which would help its labels; HarfBuzz keeps its own. cosmic-text was given the text anew each time. Zig cannot call C++ itself, only C: what saves the shims is that HarfBuzz has a C interface, which Zig reads from its header. The Rust ones need a crate with a C interface, and Cargo in the build. HarfBuzz was built for WASI and asks for three to eight system functions, which the page or Gatewise has to stand in for.

## Open

- The toolkit's name, and its licence, which Graven's libraries (LGPL) and Gatewise (AGPL) both have to be able to use; and how it draws natively.
- How it does text input, the clipboard and screen readers, which HTML gives and a canvas does not.
- The netlist's final form, and how it says blocks and mappings.
- Whether swallowing short pulses is a modifier, as above, or part of the base.
- Whether a wire starts unknown, or from the seed.
- Whether compiled simulations need an exception in the licence.
