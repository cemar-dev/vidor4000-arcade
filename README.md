# Vidor4000 Arcade

Arcade hardware cores for the **Arduino MKR Vidor 4000**, implemented in the board's Intel Cyclone 10 LP FPGA (10CL016).

The original arcade boards are recreated in the FPGA: processors, video and sound run in hardware, not in a software emulator. The picture and the sound go to an HDMI TV, the controls come from a PlayStation 4 controller or a USB keyboard, and the game ROMs are read from a microSD card.

> **No game ROMs are included.** You must supply your own files, and have the right to use them.

## Cores

| Core | Original hardware | Status |
|---|---|---|
| `pacman` | Z80, three-voice wavetable sound | works on the board |
| `arkanoid` | Z80, 68705 microcontroller, YM2149 sound | works on the board |

| Feature | Status |
|---|---|
| HDMI video, 800×600 at 60 Hz | works on the board |
| HDMI audio, 48 kHz | works on the board |
| ROMs from microSD | works on the board |
| PlayStation 4 controller (USB) | works on the board |
| USB keyboard | implemented, not tested on the board |

## What you need

- Arduino MKR Vidor 4000
- Arduino MKR MEM Shield and a FAT32-formatted microSD card
- a micro HDMI cable and a TV or monitor that accepts 800×600 at 60 Hz (sound needs speakers on the TV or monitor)
- a PlayStation 4 controller or a USB keyboard, a Y (OTG) cable and a power supply
- a USB cable to upload the sketch
- Arduino IDE with the **Arduino SAMD Boards** package and the **SD** and **USB Host Library SAMD** libraries
- the ROMs of the game (see below)

## ROMs on the microSD card

Each game has its own folder inside `/arcade`. File names and sizes must match exactly.

### Pac-Man: `/arcade/pacman`

| File | Content | Size |
|---|---|---|
| `pacman.6e` | program | 4096 bytes |
| `pacman.6f` | program | 4096 bytes |
| `pacman.6h` | program | 4096 bytes |
| `pacman.6j` | program | 4096 bytes |
| `pacman.5e` | characters | 4096 bytes |
| `pacman.5f` | sprites | 4096 bytes |
| `82s123.7f` | palette | 32 bytes |
| `82s126.4a` | color table | 256 bytes |
| `82s126.1m` | sound waveforms | 256 bytes |

### Arkanoid: `/arcade/arkanoid`

The files must be renamed, because the SD library only accepts short names.

| File on the card | Original name | Content | Size |
|---|---|---|---|
| `ic17.bin` | `a75-01-1.ic17` | program | 32768 bytes |
| `ic16.bin` | `a75-11.ic16` | program | 32768 bytes |
| `ic14.bin` | `arkanoid_68705p5.ic14` | 68705 microcontroller | 2048 bytes |
| `ic64.bin` | `a75-03.ic64` | graphics | 32768 bytes |
| `ic63.bin` | `a75-04.ic63` | graphics | 32768 bytes |
| `ic62.bin` | `a75-05.ic62` | graphics | 32768 bytes |
| `ic24.bin` | `a75-07.ic24` | palette, red | 512 bytes |
| `ic23.bin` | `a75-08.ic23` | palette, green | 512 bytes |
| `ic22.bin` | `a75-09.ic22` | palette, blue | 512 bytes |

Without the ROMs both cores show a test screen.

## Building

**With GitHub Actions:** in the *Actions* tab, run **Compila core** manually and enter the name of the core, `pacman` or `arkanoid`. The workflow downloads Quartus from a private repository and needs the `BUILD_TOOLS_TOKEN` secret: if you fork the project you have to adapt that step.

**Locally:** with Quartus Prime Lite 18.1, open `cores/<core>/fpga/<core>.qpf`, compile, then run from the root of the repository:

```sh
python3 tools/make_bitstream.py cores/<core>/fpga/output_files/<core>.ttf cores/<core>/arduino/<core>
```

This creates `app.h` and `signature.h`, the two files that put the FPGA design into the sketch.

## Uploading to the board

1. Mount the MKR MEM Shield on the Vidor **with the board powered off** and insert the microSD card.
2. Download the `<core>-sketch` artifact and extract it, or use the sketch folder built locally.
3. Open the sketch in Arduino IDE, select the MKR Vidor 4000 board and upload it.
4. Unplug the PC and connect the Y cable: the controller or keyboard on one end, the power supply on the other.

The serial port disappears when the sketch starts, because the USB port is used for the controller. To upload again, reconnect the PC and press the board's reset button twice.

Arkanoid starts with its own `HARDWARE CHECK` screen: wait about ten seconds for the timer to reach 0.

## Controls

### PlayStation 4 controller

| Action | Pac-Man | Arkanoid |
|---|---|---|
| Move | d-pad, left stick | d-pad, left stick, touchpad |
| Fire | | Cross, Square, R1, touchpad click |
| Insert coin | Share | Share |
| Start, 1 player | Options | Options |
| Start, 2 players | Triangle | Triangle |
| Pause | PS button | PS button |

### USB keyboard

| Action | Pac-Man | Arkanoid |
|---|---|---|
| Move | arrow keys | left and right arrow |
| Fire | | Space, Ctrl |
| Insert coin | 5 | 5 |
| Start, 1 or 2 players | 1, 2 | 1, 2 |
| Pause | P | P |
| Reset the game | F12 | F12 |

Arkanoid was played with a rotary knob. Its speed can be changed with `PASSI_FRECCE` (d-pad and arrow keys), `PASSI_LEVETTA` (stick) and `PASSI_TOUCHPAD` (touchpad) at the top of `arkanoid.ino`.

### Serial monitor

With `#define COMANDI_USB 0` in the sketch, the game is controlled from the serial monitor at 115200 baud, which also shows the status of the ROMs (for example which file is missing).

## Repository layout

| Folder | Content |
|---|---|
| `common/` | parts shared by the cores: processors, sound chip, SDRAM, HDMI, clocks, pins |
| `cores/<core>/rtl` | hardware of the game |
| `cores/<core>/fpga` | Quartus project |
| `cores/<core>/arduino` | Arduino sketch |
| `cores/<core>/testrom` | original test screen, without any game data |
| `tools/` | scripts used to build the bitstream and the test screen |

Comments in the source files are in Italian.

## Use of AI

Part of this project was developed with the help of artificial intelligence, including code, simulations and documentation. The results were tested by the author on a real Arduino MKR Vidor 4000.

## Credits

- **T80** Z80 core by Daniel Wallner, with fixes by MikeJ (fpgaarcade.com). In this repository the flags set by `LD A,I` and `LD A,R` were corrected.
- **VidorPeripherals** and **VidorBitstream** by Arduino: FPGA loading code and pin assignments.
- **Lib(X)SVF** by Clifford Wolf and RIEGL Research ForschungsGmbH.
- **MAME**: its source code was used as documentation on how the original boards work.
- **MiSTer** arcade cores: consulted for comparison.

## License

Copyright (C) 2026 cemar-dev

This project is released under the **GNU General Public License v3.0**: see [LICENSE](LICENSE). You may use, modify and sell it under the terms of that license, which include making the corresponding source code available to those who receive it.

Third-party files keep their own licenses, written in the files themselves:

| Files | License |
|---|---|
| `common/cpu/z80/T80*.vhd` | BSD-style, Daniel Wallner |
| `Vidor*` and `jtag_host*` in the sketch folders | LGPL 2.1, Arduino |
| `libxsvf.h` and `tap.c` in the sketch folders | ISC-style, Clifford Wolf and RIEGL Research |
| `common/vidor/vidor_s_pins.qsf` | GPL v3, derived from Arduino's VidorBitstream |

The Arduino libraries needed by the sketch are not included and have their own licenses. **Do not distribute the binary compiled by Arduino IDE:** it combines libraries under GPL v2 only (USB Host) and GPL v3 (SD), which are not compatible with each other. Distribute the sketch as source code instead.

## Trademarks

This is an independent project, not affiliated with or endorsed by Arduino, Bandai Namco, Taito, Sony or any other rights holder. Pac-Man, Arkanoid and all other names belong to their respective owners and are used only to identify the hardware being recreated. The GPL license does not cover the games, their names or their graphics.
