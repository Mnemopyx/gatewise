-- SPDX-License-Identifier: AGPL-3.0-or-later
-- The chips of src/parts, written from the function tables and the typical
-- delays at 4.5 V of their data sheets (TI), and not from src/parts: what
-- bench/chips.zig compares with. Ports are in the order of the pins.

library ieee; use ieee.std_logic_1164.all;
entity hc138 is port (
  a, b, c, g2a_n, g2b_n, g1 : in std_logic;
  y7, y6, y5, y4, y3, y2, y1, y0 : out std_logic := 'U');
end;
architecture sheet of hc138 is
  signal y : std_logic_vector(7 downto 0);
begin
  process (all) begin
    y <= (others => '1');
    if g1 = '1' and g2a_n = '0' and g2b_n = '0' then
      case std_logic_vector'(c & b & a) is
        when "000" => y(0) <= '0';
        when "001" => y(1) <= '0';
        when "010" => y(2) <= '0';
        when "011" => y(3) <= '0';
        when "100" => y(4) <= '0';
        when "101" => y(5) <= '0';
        when "110" => y(6) <= '0';
        when "111" => y(7) <= '0';
        when others => y <= (others => 'U');
      end case;
    elsif g1 = 'U' then
      y <= (others => 'U');
    end if;
  end process;
  (y7, y6, y5, y4, y3, y2, y1, y0) <= transport y after 18 ns;
end;

library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
entity hc161 is port (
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
      n := "0000"; late_q := 21 ns; late_rco := 22 ns;
    elsif rising_edge(clk) then
      if load_n = '0' then n := d & c & b & a;
      elsif enp = '1' and ent = '1' then n := n + 1;
      end if;
      late_q := 25 ns; late_rco := 24 ns;
    end if;
    if clr_n = '0' or rising_edge(clk) then
      q <= transport std_logic_vector(n) after late_q;
      -- ENT takes 17 of it.
      if n = "1111" then by_count <= transport '1' after late_rco - 17 ns;
      else by_count <= transport '0' after late_rco - 17 ns;
      end if;
    end if;
  end process;
  (qd, qc, qb, qa) <= q;
  rco <= transport by_count and ent after 17 ns;
end;

library ieee; use ieee.std_logic_1164.all;
entity hc574 is port (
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
      if oe_n = '0' then q <= transport bits after 26 ns;
      elsif oe_n = '1' then q <= transport (others => 'Z') after 24 ns;
      end if;
    elsif oe_n = '0' then q <= transport bits after 28 ns;
    end if;
  end process;
  (q8, q7, q6, q5, q4, q3, q2, q1) <= q;
end;
