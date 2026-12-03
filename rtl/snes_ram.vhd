-- Generic (vendor-neutral) versions of the MiSTer SNES core's RAM wrappers
-- (bram.vhd, mlab.vhd use Altera megafunctions).  Same ports and timing:
-- registered address, unregistered output (one clock read latency),
-- write-first on the same port; mlab = registered write, asynchronous read.
-- q is all ones while cs = '0', as in the originals.
-- GPL-3.0

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spram_sz is
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		numwords      : integer := 2**8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM"
	);
	port (
		clock   : in  std_logic;
		address : in  std_logic_vector(addr_width-1 downto 0);
		data    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable  : in  std_logic := '1';
		wren    : in  std_logic := '0';
		q       : out std_logic_vector(data_width-1 downto 0);
		cs      : in  std_logic := '1'
	);
end entity;

architecture rtl of spram_sz is
	type mem_t is array(0 to numwords-1) of std_logic_vector(data_width-1 downto 0);
	signal mem : mem_t := (others => (others => '0'));
	signal q0  : std_logic_vector(data_width-1 downto 0);
begin
	process(clock) begin
		if rising_edge(clock) then
			if enable = '1' then
				if wren = '1' and cs = '1' then
					mem(to_integer(unsigned(address))) <= data;
					q0 <= data;
				else
					q0 <= mem(to_integer(unsigned(address)));
				end if;
			end if;
		end if;
	end process;
	q <= q0 when cs = '1' else (others => '1');
end architecture;

library ieee;
use ieee.std_logic_1164.all;

entity spram is
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		mem_init_file : string := " ";
		mem_name      : string := "MEM"
	);
	port (
		clock   : in  std_logic;
		address : in  std_logic_vector(addr_width-1 downto 0);
		data    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable  : in  std_logic := '1';
		wren    : in  std_logic := '0';
		q       : out std_logic_vector(data_width-1 downto 0);
		cs      : in  std_logic := '1'
	);
end entity;

architecture rtl of spram is
begin
	u : entity work.spram_sz
	generic map(addr_width, data_width, 2**addr_width, mem_init_file, mem_name)
	port map(clock, address, data, enable, wren, q, cs);
end architecture;

-- LUT RAM: one write port (a, write-first on both reads), a second read
-- port; both reads registered, as the block RAM wrappers
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity lutram_dp is
	generic (
		addr_width : integer := 7;
		data_width : integer := 8
	);
	port (
		clock     : in  std_logic;
		address_a : in  std_logic_vector(addr_width-1 downto 0);
		data_a    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable_a  : in  std_logic := '1';
		wren_a    : in  std_logic := '0';
		q_a       : out std_logic_vector(data_width-1 downto 0);
		address_b : in  std_logic_vector(addr_width-1 downto 0) := (others => '0');
		enable_b  : in  std_logic := '1';
		q_b       : out std_logic_vector(data_width-1 downto 0)
	);
end entity;

architecture rtl of lutram_dp is
	type mem_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
	signal mem : mem_t := (others => (others => '0'));
	attribute ram_style : string;
	attribute ram_style of mem : signal is "distributed";
begin
	process(clock) begin
		if rising_edge(clock) then
			if enable_a = '1' then
				if wren_a = '1' then
					mem(to_integer(unsigned(address_a))) <= data_a;
					q_a <= data_a;
				else
					q_a <= mem(to_integer(unsigned(address_a)));
				end if;
			end if;
			-- (a word being written through port a reads as the new data on
			-- port b too: the sound DSP's register file counts on it)
			if enable_b = '1' then
				if enable_a = '1' and wren_a = '1' and address_a = address_b then
					q_b <= data_a;
				else
					q_b <= mem(to_integer(unsigned(address_b)));
				end if;
			end if;
		end if;
	end process;
end architecture;

-- a ROM the control CPU loads: written on wclock, read on rclock (registered
-- address, one clock latency, as spram)
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ldrom is
	generic (
		addr_width : integer := 10;
		data_width : integer := 16;
		in_luts    : integer := 0      -- 1: LUT RAM instead of block RAM
	);
	port (
		wclock  : in  std_logic;
		waddr   : in  std_logic_vector(addr_width-1 downto 0);
		wdata   : in  std_logic_vector(data_width-1 downto 0);
		wren    : in  std_logic;
		rclock  : in  std_logic;
		address : in  std_logic_vector(addr_width-1 downto 0);
		q       : out std_logic_vector(data_width-1 downto 0)
	);
end entity;

architecture rtl of ldrom is
	type mem_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
	signal mem : mem_t := (others => (others => '0'));
	function sty(l: integer) return string is
	begin
		if l = 1 then return "distributed"; else return "block"; end if;
	end function;
	attribute ram_style : string;
	attribute ram_style of mem : signal is sty(in_luts);
begin
	process(wclock) begin
		if rising_edge(wclock) then
			if wren = '1' then mem(to_integer(unsigned(waddr))) <= wdata; end if;
		end if;
	end process;
	process(rclock) begin
		if rising_edge(rclock) then
			q <= mem(to_integer(unsigned(address)));
		end if;
	end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpram is
	generic (
		addr_width    : integer := 8;
		data_width    : integer := 8;
		mem_init_file : string := " "
	);
	port (
		clock     : in  std_logic;
		address_a : in  std_logic_vector(addr_width-1 downto 0);
		data_a    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable_a  : in  std_logic := '1';
		wren_a    : in  std_logic := '0';
		q_a       : out std_logic_vector(data_width-1 downto 0);
		cs_a      : in  std_logic := '1';
		address_b : in  std_logic_vector(addr_width-1 downto 0) := (others => '0');
		data_b    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable_b  : in  std_logic := '1';
		wren_b    : in  std_logic := '0';
		q_b       : out std_logic_vector(data_width-1 downto 0);
		cs_b      : in  std_logic := '1'
	);
end entity;

architecture rtl of dpram is
	type mem_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
	shared variable mem : mem_t := (others => (others => '0'));
	signal qa, qb : std_logic_vector(data_width-1 downto 0);
begin
	process(clock) begin
		if rising_edge(clock) then
			if enable_a = '1' then
				if wren_a = '1' and cs_a = '1' then
					mem(to_integer(unsigned(address_a))) := data_a;
					qa <= data_a;
				else
					qa <= mem(to_integer(unsigned(address_a)));
				end if;
			end if;
		end if;
	end process;
	process(clock) begin
		if rising_edge(clock) then
			if enable_b = '1' then
				if wren_b = '1' and cs_b = '1' then
					mem(to_integer(unsigned(address_b))) := data_b;
					qb <= data_b;
				else
					qb <= mem(to_integer(unsigned(address_b)));
				end if;
			end if;
		end if;
	end process;
	q_a <= qa when cs_a = '1' else (others => '1');
	q_b <= qb when cs_b = '1' else (others => '1');
end architecture;

-- mixed widths: port b is data_width_b = R x data_width_a wide (R = 1, 2,
-- 4 ..); word k of port a is bits k mod R of port b's word k / R (low word
-- in the low bits, as altsyncram).  Built as R banks of plain RAM.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpram_dif is
	generic (
		addr_width_a  : integer := 8;
		data_width_a  : integer := 8;
		addr_width_b  : integer := 8;
		data_width_b  : integer := 8;
		mem_init_file : string := " "
	);
	port (
		clock     : in  std_logic;
		address_a : in  std_logic_vector(addr_width_a-1 downto 0);
		data_a    : in  std_logic_vector(data_width_a-1 downto 0) := (others => '0');
		enable_a  : in  std_logic := '1';
		wren_a    : in  std_logic := '0';
		q_a       : out std_logic_vector(data_width_a-1 downto 0);
		cs_a      : in  std_logic := '1';
		address_b : in  std_logic_vector(addr_width_b-1 downto 0) := (others => '0');
		data_b    : in  std_logic_vector(data_width_b-1 downto 0) := (others => '0');
		enable_b  : in  std_logic := '1';
		wren_b    : in  std_logic := '0';
		q_b       : out std_logic_vector(data_width_b-1 downto 0);
		cs_b      : in  std_logic := '1'
	);
end entity;

architecture rtl of dpram_dif is
	constant R  : integer := data_width_b / data_width_a;
	constant LR : integer := addr_width_a - addr_width_b;
	type q_t is array(0 to R-1) of std_logic_vector(data_width_a-1 downto 0);
	signal qa   : q_t;
	signal qb   : std_logic_vector(data_width_b-1 downto 0);
	signal sel_r : integer range 0 to R-1 := 0;
begin
	banks : for k in 0 to R-1 generate
		signal we_k : std_logic;
		signal a_hi : std_logic_vector(addr_width_b-1 downto 0);
		signal we_s : std_logic;
	begin
		single : if LR = 0 generate
			we_k <= wren_a;
			a_hi <= address_a;
		end generate;
		multi : if LR > 0 generate
			we_k <= wren_a when to_integer(unsigned(address_a(LR-1 downto 0))) = k else '0';
			a_hi <= address_a(addr_width_a-1 downto LR);
		end generate;
		we_s <= we_k and cs_a;
		-- LUT RAM (the block RAMs are all spoken for); the core never
		-- writes this RAM through port b
		bank : entity work.lutram_dp
		generic map(addr_width_b, data_width_a)
		port map(
			clock     => clock,
			address_a => a_hi,
			data_a    => data_a,
			enable_a  => enable_a,
			wren_a    => we_s,
			q_a       => qa(k),
			address_b => address_b,
			enable_b  => enable_b,
			q_b       => qb((k+1)*data_width_a-1 downto k*data_width_a)
		);
	end generate;

	sel_single : if LR = 0 generate
		sel_r <= 0;
	end generate;
	sel_multi : if LR > 0 generate
		process(clock) begin
			if rising_edge(clock) then
				if enable_a = '1' then sel_r <= to_integer(unsigned(address_a(LR-1 downto 0))); end if;
			end if;
		end process;
	end generate;

	q_a <= qa(sel_r) when cs_a = '1' else (others => '1');
	q_b <= qb when cs_b = '1' else (others => '1');
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mlab is
	generic (
		addr_width : integer := 8;
		data_width : integer := 8
	);
	port (
		clock     : in  std_logic;
		rdaddress : in  std_logic_vector(addr_width-1 downto 0);
		wraddress : in  std_logic_vector(addr_width-1 downto 0);
		data      : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
		wren      : in  std_logic := '0';
		q         : out std_logic_vector(data_width-1 downto 0);
		cs        : in  std_logic := '1'
	);
end entity;

architecture rtl of mlab is
	type mem_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
	signal mem : mem_t := (others => (others => '0'));
begin
	process(clock) begin
		if rising_edge(clock) then
			if wren = '1' then mem(to_integer(unsigned(wraddress))) <= data; end if;
		end if;
	end process;
	q <= mem(to_integer(unsigned(rdaddress))) when cs = '1' else (others => '1');
end architecture;


-- two ports with a clock each (the Super FX's 512-byte code cache: port a
-- is read on the falling edge of the clock port b uses).  Port a only reads
-- (the GSU never writes through it).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpram_difclk is
	generic (
		addr_width_a  : integer := 8;
		data_width_a  : integer := 8;
		addr_width_b  : integer := 8;
		data_width_b  : integer := 8;
		mem_init_file : string := " "
	);
	port (
		clock0    : in  std_logic;
		clock1    : in  std_logic;
		address_a : in  std_logic_vector(addr_width_a-1 downto 0);
		data_a    : in  std_logic_vector(data_width_a-1 downto 0) := (others => '0');
		enable_a  : in  std_logic := '1';
		wren_a    : in  std_logic := '0';
		q_a       : out std_logic_vector(data_width_a-1 downto 0);
		cs_a      : in  std_logic := '1';
		address_b : in  std_logic_vector(addr_width_b-1 downto 0) := (others => '0');
		data_b    : in  std_logic_vector(data_width_b-1 downto 0) := (others => '0');
		enable_b  : in  std_logic := '1';
		wren_b    : in  std_logic := '0';
		q_b       : out std_logic_vector(data_width_b-1 downto 0);
		cs_b      : in  std_logic := '1'
	);
end entity;

architecture rtl of dpram_difclk is
	type mem_t is array(0 to 2**addr_width_a-1) of std_logic_vector(data_width_a-1 downto 0);
	signal mem : mem_t := (others => (others => '0'));
	signal qa, qb : std_logic_vector(data_width_a-1 downto 0);
begin
	process(clock0) begin
		if rising_edge(clock0) then
			if enable_a = '1' then
				qa <= mem(to_integer(unsigned(address_a)));
			end if;
		end if;
	end process;
	process(clock1) begin
		if rising_edge(clock1) then
			if enable_b = '1' then
				if wren_b = '1' and cs_b = '1' then
					mem(to_integer(unsigned(address_b))) <= data_b;
					qb <= data_b;
				else
					qb <= mem(to_integer(unsigned(address_b)));
				end if;
			end if;
		end if;
	end process;
	q_a <= qa when cs_a = '1' else (others => '1');
	q_b <= qb when cs_b = '1' else (others => '1');
end architecture;
