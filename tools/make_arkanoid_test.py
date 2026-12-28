#!/usr/bin/env python3
"""Crea la schermata di prova del core Arkanoid: grafica, colori,
programma per lo Z80 e per il 68705.

Tutto il contenuto e' originale. Serve z80asm. Scrive prova.h nella
cartella dello sketch, che la invia alla FPGA quando mancano le ROM.
Con --hex FILE scrive anche i 183808 byte completi, per la simulazione.
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
CORE = os.path.join(HERE, "../cores/arkanoid")

FONT = {
    " ": "0000000", "A": "EHHVHHH", "B": "UHHUHHU", "C": "EHGGGHE",
    "D": "UHHHHHU", "E": "VGGUGGV", "F": "VGGUGGG", "G": "EHGNHHE",
    "H": "HHHVHHH", "I": "E44444E", "K": "HIKOKIH", "L": "GGGGGGV",
    "M": "HRLLHHH", "N": "HPLJHHH", "O": "EHHHHHE", "P": "UHHUGGG",
    "Q": "EHHHLID", "R": "UHHUKIH", "S": "FGGE11U", "T": "V444444",
    "U": "HHHHHHE", "V": "HHHHHA4", "W": "HHHLLRH", "X": "HHA4AHH",
    "Y": "HHA4444", "Z": "V1248GV", ":": "0CC0CC0", ".": "00000CC",
    "-": "000V000",
}
HEX = {
    "0": "EHJLPHE", "1": "4C4444E", "2": "EH1248V", "3": "V2421HE",
    "4": "26AIV22", "5": "VGU11HE", "6": "68GUHHE", "7": "V124888",
    "8": "EHHEHHE", "9": "EHHF12C", "A": "EHHVHHH", "B": "UHHUHHU",
    "C": "EHGGGHE", "D": "UHHHHHU", "E": "VGGUGGV", "F": "VGGUGGG",
}
DIGIT = "0123456789ABCDEFGHIJKLMNOPQRSTUV"      # 5 bit per riga


def glyph(code):
    rows = [DIGIT.index(c) for c in code] + [0]
    return [[1 if x < 6 and r >> (5 - x) & 1 else 0 for x in range(8)] for r in rows]


def art(text):
    return [[" .o#".index(c) for c in line.ljust(32)] for line in text]


# larga 32 pixel e alta 8: due sprite
SHIP = art([
    "              ####              ",
    "             ##oo##             ",
    "     ##     ##o..o##     ##     ",
    "     ##   ###oo..oo###   ##     ",
    "    ####oooooooooooooooo####    ",
    "  ####oo................oo####  ",
    " ############################## ",
    "    ..    ....    ....    ..    "])
STAR = art([
    "       ##       ", "      #oo#      ", " ######oo###### ",
    "  ##oo....oo##  ", "    #o....o#    ", "   #oo####oo#   ",
    "  ###      ###  ", "                "])


def main():
    tiles = []

    def tile(pix):
        tiles.append(pix)
        return len(tiles) - 1

    code = {" ": tile(glyph(FONT[" "]))}
    for ch in FONT:
        if ch not in code:
            code[ch] = tile(glyph(FONT[ch]))
    digit = len(tiles)
    for ch in "0123456789ABCDEF":
        n = tile(glyph(HEX[ch]))
        code.setdefault(ch, n)
    block = tile([[1] * 8] * 8)

    def line(l, r, u, d):
        p = [[0] * 8 for _ in range(8)]
        for i in range(8):
            for w in (3, 4):
                if (i <= 4 and l) or (i >= 3 and r):
                    p[w][i] = 1
                if (i <= 4 and u) or (i >= 3 and d):
                    p[i][w] = 1
        return tile(p)

    tl, tr, bl, br = line(0, 1, 0, 1), line(1, 0, 0, 1), line(0, 1, 1, 0), line(1, 0, 1, 0)
    hor, ver = line(1, 1, 0, 0), line(0, 0, 1, 1)
    if len(tiles) & 1:
        tile([[0] * 8] * 8)

    # sprite: il carattere dispari sta a sinistra, il pari a destra
    def sprite(rows, x0):
        half = [[r[x0 + 8 + x] for x in range(8)] for r in rows]
        n = tile(half)
        tile([[r[x0 + x] for x in range(8)] for r in rows])
        return n // 2

    ship = sprite(SHIP, 0)
    sprite(SHIP, 16)
    star = sprite(STAR, 0)

    # formato gia' ruotato: per ogni riga sulla TV i piani 0, 1, 2 e un vuoto
    gfx = bytearray()
    for p in tiles:
        for row in p:
            for plane in range(3):
                gfx.append(sum(((v >> plane) & 1) << (7 - x) for x, v in enumerate(row)))
            gfx.append(0)

    # 16 colori: penna 1 piena, penna 2 chiara, penna 3 bianca
    rgb = [(15, 15, 15), (15, 0, 0), (6, 6, 6), (15, 8, 0), (15, 15, 0),
           (0, 15, 0), (0, 15, 15), (4, 8, 15), (0, 0, 15), (15, 0, 15),
           (8, 0, 15), (15, 8, 12), (8, 4, 0), (0, 8, 0), (10, 10, 10), (0, 8, 8)]
    colours = [bytearray(512) for _ in range(3)]
    for c in range(64):
        for i in range(3):
            v = rgb[c % 16][i]
            for pen, val in ((1, v), (2, (v + 15) // 2), (3, 15)):
                colours[i][c * 8 + pen] = val

    # schermo: x 0-27, y 0-31
    out = []

    def cell(x, y):
        return "VIDEO+%d" % (((29 - x) * 32 + y) * 2)

    def put(x, y, colour, codes):
        out.append("\tdw %s\n\tdb %d,%d\n\tdb %s\n" % (
            cell(x, y), colour * 8, len(codes), ",".join(map(str, codes))))

    def text(x, y, colour, s):
        put(x, y, colour, [code[c] for c in s])

    text(5, 0, 4, "VIDOR 4000 ARCADE")
    text(3, 1, 0, "PROVA CORE ARKANOID")
    put(0, 2, 8, [tl] + [hor] * 26 + [tr])
    for y in range(3, 30):
        put(0, y, 8, [ver])
        put(27, y, 8, [ver])
    put(0, 30, 8, [bl] + [hor] * 26 + [br])
    text(11, 4, 0, "COLORI")
    for y in (6, 7, 8):
        for c in range(16):
            put(6 + c, y, c, [block])
    text(10, 11, 0, "COMANDI")
    for y, s in ((13, "FUOCO"), (15, "START 1"), (17, "START 2"),
                 (19, "CREDITO"), (21, "MONETA")):
        put(4, y, 2, [block])
        text(7, y, 14, s)
    text(4, 23, 3, "MANOPOLA 68705:")
    text(5, 25, 6, "SECONDI")
    text(2, 31, 1, "ROM NON CARICATE")

    with tempfile.TemporaryDirectory() as tmp:
        with open(os.path.join(tmp, "screen.inc"), "w") as f:
            f.write("T_DIGIT:\tequ %d\nSPR_SHIP:\tequ %d\nSPR_STAR:\tequ %d\nscreen:\n"
                    % (digit, ship, star) + "".join(out) + "\tdw 0\n")
        binary = os.path.join(tmp, "test.bin")
        subprocess.run(["z80asm", "-I", tmp, "-o", binary,
                        os.path.join(CORE, "testrom/test.asm")], check=True)
        prog = open(binary, "rb").read()

    # 68705: aspetta un comando e risponde con la posizione della manopola
    mcu = bytes([
        0xA6, 0x0C, 0xB7, 0x02,     # LDA #0C  STA PORTC
        0xB7, 0x06, 0x3F, 0x04,     # STA DDRC  CLR DDRA
        0x01, 0x02, 0xFD,           # aspetta: BRCLR 0,PORTC,aspetta
        0x15, 0x02, 0xB6, 0x00,     # BCLR 2,PORTC  LDA PORTA
        0xB7, 0x10, 0x14, 0x02,     # STA 10  BSET 2,PORTC
        0xB6, 0x01, 0xB7, 0x00,     # LDA PORTB  STA PORTA
        0xA6, 0xFF, 0xB7, 0x04,     # LDA #FF  STA DDRA
        0x17, 0x02, 0x16, 0x02,     # BCLR 3,PORTC  BSET 3,PORTC
        0x3F, 0x04, 0x20, 0xE5,     # CLR DDRA  BRA aspetta
    ])

    def array(name, data):
        rows = "".join("  " + ",".join(map(str, data[i:i + 24])) + ",\n"
                       for i in range(0, len(data), 24))
        return "const unsigned char %s[%d] = {\n%s};\n\n" % (name, len(data), rows)

    with open(os.path.join(CORE, "arduino/arkanoid/prova.h"), "w") as f:
        f.write("// Schermata di prova, creata da tools/make_arkanoid_test.py.\n"
                "// Contenuto originale, nessuna parte del gioco.\n\n")
        f.write(array("PROVA_PROGRAMMA", prog))
        f.write("// 32 byte per carattere, gia' ruotati\n" + array("PROVA_GRAFICA", gfx))
        f.write("// 68705, da 100h\n" + array("PROVA_MCU", mcu))
        f.write("// 128 rossi, 128 verdi, 128 blu: si ripetono 4 volte\n"
                + array("PROVA_COLORI", b"".join(bytes(c[:128]) for c in colours)))

    if "--hex" in sys.argv:
        full = bytearray(183808)
        full[0:len(prog)] = prog
        full[0xC000:0xC000 + len(gfx)] = gfx
        rom = bytearray(2048)
        rom[0x100:0x100 + len(mcu)] = mcu
        for v in range(0x7F8, 0x800, 2):
            rom[v:v + 2] = b"\x01\x00"
        full[0x2C000:0x2C800] = rom
        full[0x2C800:] = b"".join(bytes(c) for c in colours)
        with open(sys.argv[sys.argv.index("--hex") + 1], "w") as f:
            f.write("\n".join("%02x" % b for b in full) + "\n")
    print("programma %d, grafica %d (%d caratteri), 68705 %d byte"
          % (len(prog), len(gfx), len(tiles), len(mcu)))


main()
