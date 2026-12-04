#!/usr/bin/env python3
"""Generate MRAs for the NamcoSystem1 core straight from MAME source. Engine: RodimusCoresMaster_MiSTer/tools/mra_lib.py
(its docstring has the release layout, the ioctl index map and the game-ID block).

Usage:
    gen_mra.py <releases_dir> [set ...]      (no sets: every supported set)
    gen_mra.py --check                       every GAME() in DRIVERS accounted for, every ROM_START parsed
    gen_mra.py --rom-budget                  passaudit 5c: block-RAM pages of the index-0 map vs max-game packing

Boards (variant byte): 0 test card, 1 namcos1 (Namco System 1), 2 namcos86 (Namco System 86).
"""
import re
import sys
sys.path.insert(0, "/Work/Projects/RodimusCoresMaster_MiSTer/tools")
import mra_lib

V_NS1, V_NS86 = 1, 2


class Core(mra_lib.Core):
    RBF = "NamcoSystem1"
    DRIVERS = ["namcos1.cpp", "namcos86.cpp"]   # MAME driver files in Useful Information/mame/
    PER_DRIVER = True               # machine configs / INPUT_PORTS parsed per driver; namcos86 keys carry the driver
    MACRO_HEADERS = []              # both drivers define their ROM / input macros inline
    # board master clock 49.152 MHz = rtl/pll outclk_0 (pixel /8 = 6.144 MHz, 6809 E /32, HD63701 /8).
    # Frame = 6.144 MHz / 384 / 264 = 60.606 Hz.
    CLK_HZ, FRAME_HZ = 49_152_000, 49_152_000 / 8 / (384 * 264)
    ART_NATIVE = (288, 224)         # both boards: 288 x 224 visible of 384 x 264
    PORT_SLOTS = 8                  # tankfrce4 / berabohm / faceoff: CONTROL0-1, DIPSW, COIN + IN0-IN3 (top level NP = 8)
    FOUR_PLAYERS = True             # tankfrce4 = 4 players (IN0-IN3 through the MCU at 0x1400)

    # index 0 = the dispatcher's Shared ROM blocks layout (region -> (base, size)). Boards never run together, so
    # the two boards' regions overlap. ROM_PARALLEL regions = block RAM; ROM_OFFCHIP = DDR3 (ddr_rom). The split
    # below is a PROPOSAL from the setup pre-scan, pending the owner's decision (setup note, open questions).
    REGIONS = {
        "mcu":            (0x000000, 0x001000),   # both: HD63701 internal mask ROM (cus64-64a1 / cus60-60a1)
        "nvram":          (0x001000, 0x000800),   # namcos1 mmaze / mmaze2: default NVRAM -> RAM pool block 0
        "proms":          (0x002000, 0x001420),   # namcos86: R/G, B, tile / sprite colour tables, tile decoder
        "c123tmap:mask":  (0x020000, 0x020000),   # namcos1: C123 character mask (1 bpp)
        "audiocpu":       (0x040000, 0x020000),   # namcos1: sound 6809 program (16K banks)
        "cpu1":           (0x040000, 0x010000),   # namcos86: main 6809 program
        "cpu2":           (0x050000, 0x010000),   # namcos86: sub 6809 program (+ rthunder sub bank)
        "mcusub":         (0x060000, 0x008000),   # namcos86: HD63701 external program
        "voice":          (0x080000, 0x0c0000),   # namcos1: MCU external ROM (program + DAC voice), 6 x 128K sockets
        "tiles_0":        (0x080000, 0x018000),   # namcos86: tilemap generator 0 (3 bpp)
        "tiles_1":        (0x0a0000, 0x00c000),   # namcos86: tilemap generator 1 (3 bpp)
        "bankeddata":     (0x0c0000, 0x040000),   # namcos86: main CPU 0x6000 bank (CUS115)
        "namco2":         (0x100000, 0x080000),   # namcos86: 63701X PCM samples
        "c123tmap":       (0x200000, 0x100000),   # namcos1: C123 characters (8 bpp)
        "sprite":         (0x300000, 0x100000),   # namcos1: System 1 sprite generator (4 bpp)
        "sprites":        (0x300000, 0x100000),   # namcos86: the same sprite generator
        "mainrom":        (0x400000, 0x400000),   # namcos1: main / sub program space through the C117, 8 x 512K sockets
    }
    ROM_PARALLEL = {
        "mcu":           "HD63701 opcode fetch in the same clock as the 6809 program fetches",
        "proms":         "namcos86 palette / colour lookup every pixel, same clock as tile + sprite data",
    }
    ROM_OFFCHIP = {
        "c123tmap:mask": "namcos1 C123 character mask (one 8-byte read per tile, cached per tile column)",
        "audiocpu":   "namcos1 sound program (proposal: DDR3, does not fit block RAM)",
        "cpu1":       "namcos86 main program (proposal)",
        "cpu2":       "namcos86 sub program (proposal)",
        "mcusub":     "namcos86 MCU program (proposal)",
        "voice":      "namcos1 MCU program + voice, up to 576K (proposal)",
        "tiles_0":    "namcos86 tiles, up to 96K (proposal; 144K with tiles_1 does not fit next to the RAM pool)",
        "tiles_1":    "namcos86 tiles, up to 48K (proposal)",
        "bankeddata": "namcos86 banked data, up to 256K (proposal)",
        "namco2":     "namcos86 63701X PCM, up to 384K (proposal)",
        "c123tmap":   "namcos1 characters, up to 1M (proposal)",
        "sprite":     "namcos1 sprites, up to 1M (proposal)",
        "sprites":    "namcos86 sprites, up to 896K (proposal)",
        "mainrom":    "namcos1 program space, up to 768K loaded (proposal)",
    }

    SUPPORTED = {
        **{("ns1", f"init_{i}"): V_NS1 for i in (
            "shadowld", "dspirit", "blazer", "pacmania", "galaga88", "ws", "berabohm", "alice", "bakutotu",
            "wldcourt", "splatter", "faceoff", "rompers", "blastoff", "ws89", "dangseed", "ws90", "pistoldm",
            "soukobdx", "puzlclub", "tankfrce", "tankfrc4")},
        ("quester", "init_quester"): V_NS1,
        **{("namcos86.cpp", m, "init_namco86"): V_NS86 for m in ("hopmappy", "roishtar", "genpeitd", "rthunder", "wndrmomo")},
    }
    # mmaze / mmaze2 were skipped until mra_lib parsed the decimal-0 ROM_LOAD offset of "mmaze.nv" (master fix 2026-12-02)
    SKIP = {}

    PORTS = [("CONTROL0",), ("CONTROL1",), ("DIPSW",), ("COIN",), ("IN0",), ("IN1",), ("IN2",), ("IN3",)]
    PORTS_BY_MACHINE = {
        # PADDLE0 / PADDLE1 are MAME's fake dial ports: the board reads the paddles through CONTROL0 / CONTROL1 bits 0-3
        # (strobe-multiplexed, quester_state::paddle_r) from the top level's paddle inputs, not through the input map
        "quester": [("CONTROL0",), ("CONTROL1",), ("DIPSW",), ("COIN",)],
        **{m: [("IN0",), ("IN1",), ("IN2",), ("DSWA",), ("DSWB",)]
           for m in ("hopmappy", "roishtar", "genpeitd", "rthunder", "wndrmomo")},
    }

    NVRAM = {"ns1": 2048, "quester": 2048}      # namcos1: 2K battery RAM on the MCU bus (0xC800); + scores (below)
    HISCORE_CPUS = ("@:cpu1",)                  # namcos86 main CPU tag in hiscore.dat
    # hiscore header: ACCESS_PAUSEPAD (byte 14) = 0x80 instead of the fleet's 00. hiscore.v reads / writes game RAM
    # ACCESS_PAUSEPAD clocks after it requests the pause, without waiting for `paused`; both boards hand their RAM port to
    # the hiscore port 64 clocks into a pause (the last CPU slot has finished). With 00 the boot-time sentinel checks
    # read CPU traffic, fail and retry ~100k times a frame -> CPUs starved, black screen (HW + sim 2026-12-04), and the
    # OSD-open extract saved garbage for its first ~64 clocks. 128 clocks > 64 + the pause module's latency.
    HISCORE_HEADER_TAIL = "00 FF 00 02 00 02 00 01 11 11 80 00"
    # reference set -> frame its hiscore.dat ranges hold their defaults (the engine adds 2 for START_WAIT). Measured
    # 2026-12-03 in MAME (every frame read through cpu1's space, last change in 4000 frames) + 2 (the core runs 2 frames
    # behind MAME, Hopping Mappy pixel compare): hopmappy table at 29, rthunder 134 (RAM test 42-47, cleared 133),
    # skykiddx 498 (RAM test fill 294), wndrmomo 924 (RAM test 316-387, zeros until the first attract cycle ends).
    HISCORE_INIT_FRAME = {"hopmappy": 31, "rthunder": 136, "skykiddx": 500, "wndrmomo": 926,
                          # namcos1 (MAME + 6: the core runs ~6 frames behind MAME on this board): last boot-time write
                          # of each table, after which its start / end sentinels hold (MAME, 1800 frames)
                          "blastoff": 461, "pacmania": 142, "pacmaniaj": 142, "berabohm": 17, "splatter": 140,
                          "galaga88": 200, "quester": 150, "puzlclub": 715, "rompers": 709, "dspirit": 163,
                          "bakutotu": 192, "dangseed": 130, "blazer": 166,
                          # gated sets (NS1_HS_DROP): the frame their hiscore.dat gate entry first matches, + 6
                          "boxyboy": 249, "mmaze": 167, "pistoldm": 718}

    # namcos1: the 2 KB battery RAM holds the settings, but hiscore.dat's score ranges are in CPU work RAM / scratchpad,
    # outside it (owner 2026-12-03: save both) -> save file = the NVRAM (bytes 0-2047) + the ranges (top level splits
    # it: nvram.v / hiscore.v). hiscore.dat gives main / sub CPU logical addresses; the board's hiscore port takes the
    # C117 virtual address: the 8K virtual page each set's ranges sit in (MAME 2026-12-03: every range matched exactly
    # one RAM page on all 301 compared frames) + (addr & 0x1FFF).
    NS1_HS_PAGE = {"boxyboy": 0x300000, "mmaze": 0x300000, "pistoldm": 0x2FC000, "blastoff": 0x300000, "pacmania": 0x2FC000, "pacmaniaj": 0x2FC000, "berabohm": 0x300000,
                   "splatter": 0x300000, "galaga88": 0x300000, "quester": 0x2FC000, "puzlclub": 0x2FC000,
                   "rompers": 0x300000, "dspirit": 0x300000, "bakutotu": 0x300000, "dangseed": 0x2FC000,
                   "blazer": 0x300000}

    # hiscore.dat gate entries: a counter whose start / end bytes match only at one moment, used as a "restore when the
    # counter reaches N" delay for MAME's plugin, not score data (MAME 2026-12-03/04: boxyboy 500F = seconds timer, 03 at
    # f243; mmaze 1100 = frame counter, 95 at ~f161; pistoldm 015C = 05 00 00 xx, xx cycling every 32 frames, 05..00 at
    # f712). Dropped here; HISCORE_INIT_FRAME = the gate frame instead, so START_WAIT keeps the delay.
    NS1_HS_DROP = {"boxyboy": {("@:maincpu", 0x500F)}, "mmaze": {("@:maincpu", 0x1100)},
                   "pistoldm": {("@:maincpu", 0x015C)}}

    def hiscore_xml(self, g):
        if g["machine"] not in self.NVRAM:
            return super().hiscore_xml(g)
        lines = self.hiscores.get(g["name"]) or self.hiscores.get(self.HISCORE_FROM.get(g["name"], ""))
        ref = next((k for k in self.NS1_HS_PAGE if lines and self.hiscores.get(k) == lines), None)
        if not lines or ref is None:
            if lines:
                print(f'{g["name"]}: hiscore.dat entry not usable on namcos1 (sentinels never hold), NVRAM only')
            return super().hiscore_xml(g)
        ents = []
        for line in lines:
            if line.startswith("@delay="):
                continue
            f = line.split(",")
            if f[0] not in ("@:maincpu", "@:subcpu") or f[1] != "program":
                raise SystemExit(f'{g["name"]}: unsupported hiscore.dat line {line}')
            if (f[0], int(f[2], 16)) in self.NS1_HS_DROP.get(ref, set()):
                continue
            ents.append((self.NS1_HS_PAGE[ref] + (int(f[2], 16) & 0x1FFF), int(f[3], 16), int(f[4], 16), int(f[5], 16)))
        total = sum(n for _, n, _, _ in ents)
        assert total <= 512, (g["name"], total)                 # top level HS_SCOREWIDTH 9
        rows = "\n".join(f"            {a >> 24 & 0xFF:02X} {a >> 16 & 0xFF:02X} {a >> 8 & 0xFF:02X} {a & 0xFF:02X} "
                         f"{n >> 8:02X} {n & 0xFF:02X} {st:02X} {en:02X}" for a, n, st, en in ents)
        wait = round((self.HISCORE_INIT_FRAME[ref] + 2) / self.FRAME_HZ * self.CLK_HZ)
        header = " ".join(f"{b:02X}" for b in wait.to_bytes(4, "big")) + " " + self.HISCORE_HEADER_TAIL
        nv = self.NVRAM[g["machine"]]
        return f"""
    <!-- Index 3: hiscore config (MAME hiscore.dat, C117 virtual addresses), index 4: NVRAM ({nv} bytes) + scores -->
    <rom index="3" md5="none">
        <part>
            {header}
{rows}
        </part>
    </rom>
    <rom index="4"></rom>
    <nvram index="4" size="{nv + total}"></nvram>
"""

    # ---- board table: 32 bytes at index 0 0x001800, latched by the dispatcher during the download ----
    #   0x00-0x07  mainrom socket 0-7 (512K each, virtual 0x400000 + n * 0x80000): ROM size code, log2(size / 64K)
    #              (0 = 64K ... 3 = 512K; the board mirrors a smaller ROM over its socket), 0xFF = empty socket
    #   0x08-0x0D  voice socket 0-5 (128K each, MCU bank ROM): 0 = 64K, 1 = 128K, 0xFF = empty
    #   0x10       key custom type (0 none, 1, 2, 3), 0x11 key id (low 8 bits),
    #   0x12-0x17  type 3: reg, rng, swap4_arg, swap4, bottom4, top4 (0x0F = absent: MAME -1)
    #   0x18       control interface board: 0 none, 1 quester paddles, 2 berabohm pressure buttons, 3 faceoff / tankfrc4
    # mra_lib places a ROM_RELOAD mirror only once, so the socket sizes come from the first load; the key config is
    # read from MAME's own init_<game>() (namcos1_m.cpp), following calls to other init_ functions.
    BOARD_TABLE = 0x001800
    SOCKETS = {"mainrom": (0x400000, 0x80000, 0, 8), "voice": (0x080000, 0x20000, 8, 6)}

    def key_config(self, init):
        import re
        if not hasattr(self, "_key_src"):
            self._key_src = (self.core / "Useful Information" / "mame" / "namcos1_m.cpp").read_text()
        src = self._key_src
        m = re.search(r"void namcos1_state::%s\(\)\n\{\n(.*?)^\}" % re.escape(init), src, re.S | re.M)
        if not m:
            return None
        body = m.group(1)
        k = re.search(r"key_type_([123])_init\(([^)]*)\)", body)
        if k:
            args = [int(a.split("/*")[0].strip(), 0) for a in k.group(2).split(",")]
            return int(k.group(1)), args
        c = re.search(r"\b(init_\w+)\(\);", body)
        return self.key_config(c.group(1)) if c else None

    # berabohm: MAME buttons 1-3 = punch weak / medium / strong (IN1, IN3), 4-6 = jump weak / medium / strong (IN0, IN2)
    # (checked in the reference: button 1 punches, button 4 jumps); the MRA keeps MAME's numbering on the standard ids.
    # Owner layout (A weak punch, B weak jump, X strong punch, Y strong jump, Button 5 / 6 medium punch / jump, no
    # default) = a wire in the top level (flags2 bit 1, before ctl_ids); the MRA names describe the pad slots after it.
    BERABOHM_NAMES = ("Weak Punch,Weak Jump,Strong Punch,Strong Jump,Coin,Start 1P,Start 2P,Pause,"
                      "Medium Punch,Medium Jump,-")

    # faceoff: each player has two sticks with a button on each (IN0 / IN2 = left stick + button 1, IN1 / IN3 = right
    # stick + button 2). Owner layout: the two buttons on A / B, the right stick off the face buttons: its pad slots are
    # "-" (skipped, MiSTer spec), so only the analog right stick drives it (top level: right-stick ids = pad button |
    # analog right stick); default= = one positional key per named button, as everywhere.
    # roishtar (namcos86): one player, two sticks + buttons 1 / 2 -> the same owner layout (2026-12-03: buttons on A / B,
    # right stick off the face buttons).
    # service inputs (fleet rule: every service-type input gets a named J1 slot, no pad default, its key still works):
    # id 50 = the service switch (namcos1 SERVICE2 "Service Button", namcos86 SERVICE "service switch from the edge
    # connector") = Service key | J1 slot 11; id 51 = the service coin (SERVICE1) = Tilt key | J1 slot 12
    # (Arcade-NamcoSystem1.sv; the fleet table puts all three on id 22)
    CTL = {**mra_lib.Core.CTL, ("SERVICE", 0): 50, ("SERVICE2", 0): 50, ("SERVICE1", 0): 51}

    def mra(self, g, games, with_art=False):
        text = super().mra(g, games, with_art)
        if g["init"] == "init_berabohm":
            old = '<buttons names="Fire,Button 2,Button 3,Button 4,Coin,Start 1P,Start 2P,Pause,Button 5,Button 6,-" '
            assert text.count(old) == 1, g["name"]
            text = text.replace(old, f'<buttons names="{self.BERABOHM_NAMES}" ')
        if g["init"] == "init_faceoff" or g["name"] == "roishtar":
            b1, b2 = ("Left Button", "Right Button") if g["init"] == "init_faceoff" else ("Fire", "Button 2")
            old = '<buttons names="Fire,Button 2,R Right,R Left,Coin,Start 1P,Start 2P,Pause,R Down,R Up,-" ' \
                  'default="R,,A,Y,Select,Start,,L,B,X"/>'
            new = f'<buttons names="{b1},{b2},-,-,Coin,Start 1P,Start 2P,Pause,-,-,-" ' \
                  'default="A,B,Select,Start,R,L"/>'
            assert text.count(old) == 1, g["name"]
            text = text.replace(old, new)
        m = re.search(r'<buttons names="([^"]*)"', text)
        assert m and len(m.group(1).split(",")) == 11, g["name"]
        text = text.replace(m.group(0), f'<buttons names="{m.group(1)},Service,Service Coin"')
        return text

    def flags2(self, g):
        """flags2 bit 0: MAME ROT180 (the monitor is mounted upside down); the dispatcher XORs it into the CRT Flip.
        bit 1: berabohm pad layout (top level wire, see BERABOHM_NAMES)."""
        return (0x01 if g["rot"] == "ROT180" else 0) | (0x02 if g["init"] == "init_berabohm" else 0)

    NS86_MACHINES = ("hopmappy", "roishtar", "genpeitd", "rthunder", "wndrmomo")   # board table byte 0 (namcos86_board)

    def index0(self, segs, g, variant):
        if variant == V_NS86:
            # namcos86 board table: 0 = machine (sub CPU / MCU map), 1 = ROM / voice expansion board present (bankeddata)
            # 2 / 3 = tiles_0 / tiles_1 plane size (region / 3) = 0x2000 << n; 4 = sprite bank size (region / 4096)
            # = 64 << n (the reference's sprite_bank_cb: element count / 8)
            rs = {x.get("region"): x.get("rsize") for x in segs if x.get("rsize")}
            def lg(v, unit):
                n = 0
                while (unit << n) < v:
                    n += 1
                assert unit << n == v, (g["name"], hex(v))
                return n
            table = [self.NS86_MACHINES.index(g["machine"]), int(any(x.get("region") == "bankeddata" for x in segs)),
                     lg(rs["tiles_0"] // 3, 0x2000), lg(rs["tiles_1"] // 3, 0x2000), lg(rs["sprites"] // 4096, 64)]
            table += [0] * 27
            cfg = [dict(name=None, crc=None, fill=v, src=0, addr=self.BOARD_TABLE + i, len=1, region="board_table")
                   for i, v in enumerate(table)]
            return sorted(segs + cfg, key=lambda x: x["addr"]), []
        if variant != V_NS1:
            return segs, []
        table = [0xFF] * 14 + [0] * 18
        for x in segs:
            r = self.SOCKETS.get(x.get("region"))
            if r is None or x.get("fill") is not None:
                continue
            base, size, at, n = r
            sock = (x["addr"] - base) // size
            assert 0 <= sock < n, (g["name"], x["name"], hex(x["addr"]))
            end = x["addr"] - base - sock * size + x["len"]
            code = 0
            while (0x10000 << code) < end:
                code += 1
            if table[at + sock] == 0xFF or table[at + sock] < code:
                table[at + sock] = code
        # 0x18: control interface board (namcos1_board): 1 quester paddles, 2 berabohm pressure buttons,
        # 3 faceoff / tankfrc4 input multiplexer
        table[0x18] = 1 if g["machine"] == "quester" else 2 if g["init"] == "init_berabohm" else \
            3 if g["init"] in ("init_faceoff", "init_tankfrc4") else 0
        kc = self.key_config(g["init"])
        if kc:
            kt, args = kc
            table[0x10], table[0x11] = kt, args[0] & 0xFF
            if kt == 3:
                table[0x12:0x18] = [0x0F if a < 0 else a for a in args[1:7]]
        else:
            table[0x12:0x18] = [0x0F] * 6
        cfg = [dict(name=None, crc=None, fill=v, src=0, addr=self.BOARD_TABLE + i, len=1, region="board_table")
               for i, v in enumerate(table)]
        return sorted(segs + cfg, key=lambda x: x["addr"]), []


if __name__ == "__main__":
    Core().main(sys.argv)
