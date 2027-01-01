-- SPDX-License-Identifier: AGPL-3.0-or-later
-- The chips of src/parts, written from the function tables and the typical
-- delays at 4.5 V of their data sheets (TI), and not from src/parts: what
-- bench/chips.zig compares with. Ports are in the order of the pins. With
-- `slow` they have the longest delays of the 74 series.

package sheet is
  function by(slow : boolean; typ, max : time) return time;
end;
package body sheet is
  function by(slow : boolean; typ, max : time) return time is
  begin
    if slow then return max; else return typ; end if;
  end;
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all; use ieee.numeric_std.all;
entity hc138 is generic (slow : boolean := false); port (
  a, b, c, g2a_n, g2b_n, g1 : in std_logic;
  y7, y6, y5, y4, y3, y2, y1, y0 : out std_logic := 'U');
end;
architecture sheet of hc138 is
  signal y : std_logic_vector(7 downto 0);
  -- '1' where the address is n, and '0' as soon as one bit of it is not,
  -- whether or not the others are known.
  function at(x2, x1, x0 : std_logic; n : unsigned(2 downto 0)) return std_logic is
  begin
    return (x2 xnor n(2)) and (x1 xnor n(1)) and (x0 xnor n(0));
  end;
begin
  each : for i in 0 to 7 generate
    y(i) <= not (g1 and not g2a_n and not g2b_n and at(c, b, a, to_unsigned(i, 3)));
  end generate;
  (y7, y6, y5, y4, y3, y2, y1, y0) <= transport y after by(slow, 18 ns, 45 ns);
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all; use ieee.numeric_std.all;
entity hc161 is generic (slow : boolean := false); port (
  clr_n, clk, a, b, c, d, enp, load_n, ent : in std_logic;
  qd, qc, qb, qa, rco : out std_logic := 'U');
end;
architecture sheet of hc161 is
  signal count : unsigned(3 downto 0) := "UUUU";
  signal q : std_logic_vector(3 downto 0) := "UUUU";
  signal by_count : std_logic := 'U';
begin
  process (clr_n, clk)
    variable n : unsigned(3 downto 0) := "UUUU";
    variable late_q, late_rco : time;
  begin
    if clr_n = '0' then
      n := "0000"; late_q := by(slow, 21 ns, 53 ns); late_rco := by(slow, 22 ns, 55 ns);
    elsif rising_edge(clk) then
      if load_n = '0' then n := d & c & b & a;
      elsif enp = '1' and ent = '1' then n := n + 1;
      end if;
      late_q := by(slow, 25 ns, 51 ns); late_rco := by(slow, 24 ns, 54 ns);
    end if;
    if clr_n = '0' or rising_edge(clk) then
      q <= transport std_logic_vector(n) after late_q;
      -- ENT takes 17 of it.
      if n = "1111" then by_count <= transport '1' after late_rco - by(slow, 17 ns, 49 ns);
      else by_count <= transport '0' after late_rco - by(slow, 17 ns, 49 ns);
      end if;
    end if;
  end process;
  (qd, qc, qb, qa) <= q;
  rco <= transport by_count and ent after by(slow, 17 ns, 49 ns);
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity hc574 is generic (slow : boolean := false); port (
  oe_n, d1, d2, d3, d4, d5, d6, d7, d8, clk : in std_logic;
  q8, q7, q6, q5, q4, q3, q2, q1 : out std_logic := 'U');
end;
architecture sheet of hc574 is
  signal bits : std_logic_vector(8 downto 1) := (others => 'U');
  signal q : std_logic_vector(8 downto 1) := (others => 'U');
begin
  process (clk) begin
    if rising_edge(clk) then bits <= d8 & d7 & d6 & d5 & d4 & d3 & d2 & d1; end if;
  end process;
  process (bits, oe_n) begin
    if oe_n'event then
      if oe_n = '0' then q <= transport bits after by(slow, 26 ns, 38 ns);
      elsif oe_n = '1' then q <= transport (others => 'Z') after by(slow, 24 ns, 38 ns);
      end if;
    elsif oe_n = '0' then q <= transport bits after by(slow, 28 ns, 45 ns);
    end if;
  end process;
  (q8, q7, q6, q5, q4, q3, q2, q1) <= q;
end;

-- One line of a 245, one way, as it is inside: what comes through the line and
-- what enables its output are each on their way, and meet at the pin.
library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity hc245_line is generic (way : std_ulogic; slow : boolean); port (
  dir, oe_n, from_pin : in std_logic; to_pin : out std_logic := 'U');
end;
architecture sheet of hc245_line is
  signal through, enabled : std_ulogic := 'X';
  signal enable : std_ulogic;
begin
  through <= transport to_x01(from_pin) after by(slow, 15 ns, 26 ns);
  enable <= (not oe_n) and (dir xnor way);
  enabled <= transport '1' after by(slow, 23 ns, 58 ns) when enable = '1' else '0' after by(slow, 25 ns, 50 ns) when enable = '0' else 'X' after by(slow, 23 ns, 58 ns);
  to_pin <= through when enabled = '1' else 'Z' when enabled = '0' else 'X';
end;

library ieee; use ieee.std_logic_1164.all; use work.sheet.all;
entity hc245 is generic (slow : boolean := false); port (
  dir, oe_n : in std_logic;
  a1, a2, a3, a4, a5, a6, a7, a8, b8, b7, b6, b5, b4, b3, b2, b1 : inout std_logic);
end;
architecture sheet of hc245 is begin
  ab1 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a1, b1);
  ba1 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b1, a1);
  ab2 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a2, b2);
  ba2 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b2, a2);
  ab3 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a3, b3);
  ba3 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b3, a3);
  ab4 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a4, b4);
  ba4 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b4, a4);
  ab5 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a5, b5);
  ba5 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b5, a5);
  ab6 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a6, b6);
  ba6 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b6, a6);
  ab7 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a7, b7);
  ba7 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b7, a7);
  ab8 : entity work.hc245_line generic map ('1', slow) port map (dir, oe_n, a8, b8);
  ba8 : entity work.hc245_line generic map ('0', slow) port map (dir, oe_n, b8, a8);
end;
