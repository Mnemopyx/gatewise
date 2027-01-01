-- SPDX-License-Identifier: AGPL-3.0-or-later
-- The chips of src/parts, written from the function tables and the delays of
-- their data sheets (TI), and not from src/parts: what bench/chips.zig compares
-- with. Ports are the inputs and then the outputs, in the order of the pins.
-- They are HC at 4.5 V or, with `ls`, LS at 5 V, typical or, with `slow`, the
-- longest.

library ieee; use ieee.std_logic_1164.all;
package sheet is
  type delays is record rise, fall : time; end record;
  -- From the sheet of HC, and from that of LS: to rise typical and longest,
  -- and to fall.
  function by(ls, slow : boolean; typ, max, r_typ, r_max, f_typ, f_max : time) return delays;
  function late(v : std_ulogic; d : delays) return time;
end;
package body sheet is
  function by(ls, slow : boolean; typ, max, r_typ, r_max, f_typ, f_max : time) return delays is
  begin
    if ls and slow then return (r_max, f_max); elsif ls then return (r_typ, f_typ);
    elsif slow then return (max, max); else return (typ, typ); end if;
  end;
  function late(v : std_ulogic; d : delays) return time is
  begin
    if v = '1' then return d.rise; elsif v = '0' then return d.fall; else return minimum(d.rise, d.fall); end if;
  end;
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all; use ieee.numeric_std.all;
entity sn138 is generic (ls, slow : boolean := false); port (
  a, b, c, g2a_n, g2b_n, g1 : in std_logic;
  y7, y6, y5, y4, y3, y2, y1, y0 : out std_logic := 'U');
end;
architecture sheet of sn138 is
  constant address : delays := by(ls, slow, 18 ns, 45 ns, 21 ns, 27 ns, 20 ns, 39 ns);
  constant enable : delays := by(ls, slow, 18 ns, 39 ns, 14 ns, 26 ns, 13 ns, 38 ns);
  signal y, line : std_logic_vector(7 downto 0) := (others => 'U');
  -- '1' where the address is n, and '0' as soon as one bit of it is not,
  -- whether or not the others are known.
  function at(x2, x1, x0 : std_logic; n : unsigned(2 downto 0)) return std_logic is
  begin
    return (x2 xnor n(2)) and (x1 xnor n(1)) and (x0 xnor n(0));
  end;
begin
  each : for i in 0 to 7 generate
    -- The address is on its way for as much longer, and then meets the
    -- enables. A line that rises has its output fall.
    process (a, b, c) variable v : std_ulogic; begin
      v := at(c, b, a, to_unsigned(i, 3));
      line(i) <= transport v after late(v, (address.fall - enable.fall, address.rise - enable.rise));
    end process;
    process (line(i), g1, g2a_n, g2b_n) variable v : std_ulogic; begin
      v := not (g1 and not g2a_n and not g2b_n and line(i));
      y(i) <= transport v after late(v, enable);
    end process;
  end generate;
  (y7, y6, y5, y4, y3, y2, y1, y0) <= y;
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all; use ieee.numeric_std.all;
entity sn161 is generic (ls, slow : boolean := false); port (
  clr_n, clk, a, b, c, d, enp, load_n, ent : in std_logic;
  qd, qc, qb, qa, rco : out std_logic := 'U');
end;
architecture sheet of sn161 is
  constant clk_q : delays := by(ls, slow, 25 ns, 51 ns, 13 ns, 24 ns, 18 ns, 27 ns);
  constant clr_q : delays := by(ls, slow, 21 ns, 53 ns, 20 ns, 28 ns, 20 ns, 28 ns);
  constant clk_rco : delays := by(ls, slow, 24 ns, 54 ns, 20 ns, 35 ns, 18 ns, 35 ns);
  -- The sheet of LS has none.
  constant clr_rco : delays := by(ls, slow, 22 ns, 55 ns, 20 ns, 28 ns, 20 ns, 28 ns);
  constant ent_rco : delays := by(ls, slow, 17 ns, 49 ns, 9 ns, 14 ns, 9 ns, 14 ns);
  signal q : std_logic_vector(3 downto 0) := "UUUU";
  signal by_count, carry : std_logic := 'U';
begin
  process (clr_n, clk)
    variable n : unsigned(3 downto 0) := "UUUU";
    variable to_q, to_rco : delays;
    variable full : std_ulogic;
  begin
    if clr_n = '0' then
      n := "0000"; to_q := clr_q; to_rco := clr_rco;
    elsif rising_edge(clk) then
      if load_n = '0' then n := d & c & b & a;
      elsif enp = '1' and ent = '1' then n := n + 1;
      end if;
      to_q := clk_q; to_rco := clk_rco;
    end if;
    if clr_n = '0' or rising_edge(clk) then
      for i in 0 to 3 loop q(i) <= transport n(i) after late(n(i), to_q); end loop;
      -- From ENT on is part of it.
      if n = "1111" then full := '1'; else full := '0'; end if;
      by_count <= transport full after late(full, to_rco) - late(full, ent_rco);
    end if;
  end process;
  (qd, qc, qb, qa) <= q;
  process (by_count, ent) variable v : std_ulogic; begin
    v := by_count and ent;
    carry <= transport v after late(v, ent_rco);
  end process;
  rco <= carry;
end;

-- The register of the 574 and the 374.
library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity eight is generic (ls, slow : boolean := false); port (
  oe_n, clk : in std_logic; d : in std_logic_vector(8 downto 1);
  q : out std_logic_vector(8 downto 1) := (others => 'U'));
end;
architecture sheet of eight is
  constant clk_q : delays := by(ls, slow, 28 ns, 45 ns, 15 ns, 28 ns, 19 ns, 28 ns);
  constant enable : delays := by(ls, slow, 26 ns, 38 ns, 20 ns, 26 ns, 21 ns, 28 ns);
  constant disable : delays := by(ls, slow, 24 ns, 38 ns, 15 ns, 28 ns, 12 ns, 20 ns);
  signal bits : std_logic_vector(8 downto 1) := (others => 'U');
begin
  process (clk) begin
    if rising_edge(clk) then bits <= d; end if;
  end process;
  process (bits, oe_n)
    variable told : time := 0 ns;
    variable sent : std_logic_vector(8 downto 1) := (others => 'U');
  begin
    for i in 1 to 8 loop
      if oe_n'event then
        if oe_n = '0' then
          told := now; sent(i) := bits(i); q(i) <= transport sent(i) after late(sent(i), enable);
        elsif oe_n = '1' then
          q(i) <= transport 'Z' after late(sent(i), disable); sent(i) := 'Z';
        end if;
      elsif oe_n = '0' then
        sent(i) := bits(i);
        -- No sooner than it drives at all.
        q(i) <= transport sent(i) after maximum(late(sent(i), clk_q), told + late(sent(i), enable) - now);
      end if;
    end loop;
  end process;
end;

library ieee; use ieee.std_logic_1164.all;
entity sn574 is generic (ls, slow : boolean := false); port (
  oe_n, d1, d2, d3, d4, d5, d6, d7, d8, clk : in std_logic;
  q8, q7, q6, q5, q4, q3, q2, q1 : out std_logic);
end;
architecture sheet of sn574 is begin
  r : entity work.eight generic map (ls, slow) port map (oe_n, clk,
    d(1) => d1, d(2) => d2, d(3) => d3, d(4) => d4, d(5) => d5, d(6) => d6, d(7) => d7, d(8) => d8,
    q(1) => q1, q(2) => q2, q(3) => q3, q(4) => q4, q(5) => q5, q(6) => q6, q(7) => q7, q(8) => q8);
end;

library ieee; use ieee.std_logic_1164.all;
entity sn374 is generic (ls, slow : boolean := false); port (
  oe_n, d1, d2, d3, d4, clk, d5, d6, d7, d8 : in std_logic;
  q1, q2, q3, q4, q5, q6, q7, q8 : out std_logic);
end;
architecture sheet of sn374 is begin
  r : entity work.eight generic map (ls, slow) port map (oe_n, clk,
    d(1) => d1, d(2) => d2, d(3) => d3, d(4) => d4, d(5) => d5, d(6) => d6, d(7) => d7, d(8) => d8,
    q(1) => q1, q(2) => q2, q(3) => q3, q(4) => q4, q(5) => q5, q(6) => q6, q(7) => q7, q(8) => q8);
end;

-- The 04 and the 05, of which there are only those of LS.
library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity six is generic (d : delays; high : std_ulogic); port (
  a : in std_logic_vector(1 to 6); y : out std_logic_vector(1 to 6) := (others => 'U'));
end;
architecture sheet of six is begin
  each : for i in 1 to 6 generate
    process (a(i)) begin
      if a(i) = '0' then y(i) <= transport high after d.rise; elsif a(i) = '1' then y(i) <= transport '0' after d.fall; end if;
    end process;
  end generate;
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity sn04 is generic (ls, slow : boolean := true); port (
  a1, a2, a3, a4, a5, a6 : in std_logic; y1, y2, y3, y4, y5, y6 : out std_logic);
end;
architecture sheet of sn04 is begin
  r : entity work.six generic map (by(ls, slow, 0 ns, 0 ns, 9 ns, 15 ns, 10 ns, 15 ns), '1') port map (
    a(1) => a1, a(2) => a2, a(3) => a3, a(4) => a4, a(5) => a5, a(6) => a6,
    y(1) => y1, y(2) => y2, y(3) => y3, y(4) => y4, y(5) => y5, y(6) => y6);
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity sn05 is generic (ls, slow : boolean := true); port (
  a1, a2, a3, a4, a5, a6 : in std_logic; y1, y2, y3, y4, y5, y6 : out std_logic);
end;
architecture sheet of sn05 is begin
  r : entity work.six generic map (by(ls, slow, 0 ns, 0 ns, 17 ns, 32 ns, 15 ns, 28 ns), 'Z') port map (
    a(1) => a1, a(2) => a2, a(3) => a3, a(4) => a4, a(5) => a5, a(6) => a6,
    y(1) => y1, y(2) => y2, y(3) => y3, y(4) => y4, y(5) => y5, y(6) => y6);
end;

-- One line of a 245, one way, as it is inside: what comes through the line and
-- what enables its output are each on their way, and meet at the pin.
library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity sn245_line is generic (way : std_ulogic; ls, slow : boolean); port (
  dir, oe_n, from_pin : in std_logic; to_pin : out std_logic := 'U');
end;
architecture sheet of sn245_line is
  constant pass : delays := by(ls, slow, 15 ns, 26 ns, 8 ns, 12 ns, 8 ns, 12 ns);
  -- Of LS, the longer of those for high and for low.
  constant on_off : delays := by(ls, slow, 23 ns, 58 ns, 27 ns, 40 ns, 27 ns, 40 ns);
  constant off_on : delays := by(ls, slow, 25 ns, 50 ns, 15 ns, 28 ns, 15 ns, 28 ns);
  signal through, enabled : std_ulogic := 'X';
  signal enable, from : std_ulogic;
begin
  -- An input of LS takes a pin that nothing drives for high.
  from <= '1' when ls and from_pin = 'Z' else to_x01(from_pin);
  through <= transport from after pass.rise;
  enable <= (not oe_n) and (dir xnor way);
  enabled <= transport '1' after on_off.rise when enable = '1' else '0' after off_on.rise when enable = '0' else 'X' after on_off.rise;
  to_pin <= through when enabled = '1' else 'Z' when enabled = '0' else 'X';
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity sn245 is generic (ls, slow : boolean := false); port (
  dir, oe_n : in std_logic;
  a1, a2, a3, a4, a5, a6, a7, a8, b8, b7, b6, b5, b4, b3, b2, b1 : inout std_logic);
end;
architecture sheet of sn245 is begin
  ab1 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a1, b1);
  ba1 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b1, a1);
  ab2 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a2, b2);
  ba2 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b2, a2);
  ab3 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a3, b3);
  ba3 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b3, a3);
  ab4 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a4, b4);
  ba4 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b4, a4);
  ab5 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a5, b5);
  ba5 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b5, a5);
  ab6 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a6, b6);
  ba6 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b6, a6);
  ab7 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a7, b7);
  ba7 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b7, a7);
  ab8 : entity work.sn245_line generic map ('1', ls, slow) port map (dir, oe_n, a8, b8);
  ba8 : entity work.sn245_line generic map ('0', ls, slow) port map (dir, oe_n, b8, a8);
end;
