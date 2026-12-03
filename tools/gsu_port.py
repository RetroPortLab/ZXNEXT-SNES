#!/usr/bin/env python3
"""gsu_port.py IN.vhd OUT.vhd
Makes MiSTer's GSU.vhd (srg320) buildable by Vivado and usable with one
shared SRAM, without changing what it computes:

  1. A process clocked by both edges (if reset / elsif falling_edge /
     elsif rising_edge) is split into two processes, one per edge.  No
     signal is assigned in both halves (checked here).
  2. ROM and RAM accesses wait for ROM_RDY / RAM_RDY once their cycle
     counter has run out, in place of assuming the memory answers in a
     fixed time.
  3. New ports: ROM_RDY, RAM_RDY (in), ROM_REQ, RAM_REQ, GSU_ROM, GSU_RAM (out).
"""
import re, sys
src = open(sys.argv[1], newline='').read().replace('\r\n', '\n')
L = src.split('\n')

def assigned(lines):
    s = {}
    for l in lines:
        l = l.split('--')[0]
        m = re.match(r'\s*([A-Za-z_]\w*)\s*(\([^<:]*\))?(\.\w+)?\s*(<=|:=)', l)
        if m: s[m.group(1)] = m.group(4)
    return s

# ---- 1. split the two-edge processes
out, i, nsplit = [], 0, 0
while i < len(L):
    if re.match(r'\s*process\(CLK, RST_N\)', L[i]):
        j = i
        while not re.match(r'\s*end process', L[j]): j += 1
        blk = L[i:j + 1]
        fe = [k for k, l in enumerate(blk) if re.match(r"\t\telsif falling_edge\(CLK\) then", l)]
        re_ = [k for k, l in enumerate(blk) if re.match(r"\t\telsif rising_edge\(CLK\) then", l)]
        if fe and re_:
            f, r = fe[0], re_[0]
            assert f < r
            b = [k for k, l in enumerate(blk) if l.strip() == 'begin'][0]
            rs = [k for k, l in enumerate(blk) if re.match(r"\t\tif RST_N = '0' then", l)][0]
            end_if = max(k for k, l in enumerate(blk) if re.match(r"\t\tend if;", l))
            decl, reset, fall, rise = blk[1:b], blk[rs + 1:f], blk[f + 1:r], blk[r + 1:end_if]
            fa, ra = assigned(fall), assigned(rise)
            both = set(fa) & set(ra)
            assert not both, both
            def part(edge, body, names):
                used = [d for d in decl if any(re.search(r'\b%s\b' % re.escape(n), d) for n in names) ]
                p = ['\tprocess(CLK, RST_N)'] + used + ['\tbegin', "\t\tif RST_N = '0' then"]
                keep = [l for l in reset if (lambda m: m and m.group(1) in names)(re.match(r'\s*([A-Za-z_]\w*)', l))]
                rest = [l for l in reset if l.strip() and l not in keep]
                p += keep + ['\t\telsif %s_edge(CLK) then' % edge] + body + ['\t\tend if;', '\tend process;']
                return p, rest
            p1, rest1 = part('falling', fall, fa)
            p2, rest2 = part('rising', rise, ra)
            lost = [l for l in reset if l.strip() and l in rest1 and l in rest2]
            assert not lost, lost
            out += p1 + [''] + p2
            nsplit += 1
            i = j + 1
            continue
    out.append(L[i]); i += 1
assert nsplit == 3, nsplit
s = '\n'.join(out)

# ---- 2. accesses wait for the memory
n = 0
for mem in ('ROM', 'RAM'):
    pat = re.compile(r'^(\t+)%s_ACCESS_CNT <= %s_ACCESS_CNT - 1;\n\1if %s_ACCESS_CNT = 0\s+then' % (mem, mem, mem), re.M)
    def sub(m, mem=mem):
        t = m.group(1)
        return (f"{t}if {mem}_ACCESS_CNT /= 0 then\n{t}\t{mem}_ACCESS_CNT <= {mem}_ACCESS_CNT - 1;\n{t}end if;\n"
                f"{t}if {mem}_ACCESS_CNT = 0 and {mem}_RDY = '1' then")
    s, k = pat.subn(sub, s); n += k
assert n == 3 + 6, n

# ---- 3. ports
a = "\t\tRAM_CE_N\t\t: out std_logic;\n"
assert s.count(a) == 1
s = s.replace(a, a + """
		-- SNESNext: one shared SRAM behind both memories
		ROM_RDY		: in std_logic := '1';		-- ROM_DI is the byte at ROM_A
		RAM_RDY		: in std_logic := '1';		-- RAM_DI is the byte at RAM_A / the write is done
		ROM_REQ		: out std_logic;				-- the GSU is waiting for the byte at ROM_A
		RAM_REQ		: out std_logic;				-- the GSU is waiting for the byte at RAM_A
		GSU_ROM		: out std_logic;				-- the GSU has the ROM (the SNES reads the dummy vectors)
		GSU_RAM		: out std_logic;				-- the GSU has the RAM
""")
a = "\tDBG_IN_CACHE <= IN_CACHE;\n"
assert s.count(a) == 1
s = s.replace(a, """	ROM_REQ <= '1' when GSU_ROM_ACCESS = '1' and (ROMST = ROMST_LOAD or ROMST = ROMST_FETCH or ROMST = ROMST_CACHE) else '0';
	RAM_REQ <= '1' when GSU_RAM_ACCESS = '1' and (RAMST = RAMST_LOAD or RAMST = RAMST_RPIX or RAMST = RAMST_FETCH or RAMST = RAMST_CACHE or
	                                             (RAMST = RAMST_PCF and PCF_RW = '0' and PCF_WO = '0')) else '0';
	GSU_ROM <= GSU_ROM_ACCESS;
	GSU_RAM <= GSU_RAM_ACCESS;

""" + a)
open(sys.argv[2], 'w').write(s)
print('gsu_port: 3 processes split, %d waits' % n)
