# HB-F1XV KEYチェッカー (HB-F1XV Key Checker)

**English** | [日本語](README.ja.md)

Version 1.1 — download the disk image from [Releases](https://github.com/MisoRamenMan/hbf1xv-keychecker/releases).

A keyboard and joypad input checker for the Sony HB-F1XV (and the HB-F1XD / F1XDJ / F1XDmk2), Japanese MSX2/MSX2+ computers.

<img width="614" alt="HB-F1XV Key Checker v1.1 (emulator preview)" src="docs/screenshot-v1.1.png" />

*Emulator preview. The font on a real MSX looks different.*

> The on-screen labels use MSX half-width katakana. Quick reference:
> `KEYﾁｪｯｶｰ` = key checker, `ｼｭｳﾘｮｳ` = quit, `ﾚﾝｼｬ` = rapid fire (Ren-Sha), `ｶﾅ` = KANA key.

## Features

- **Keyboard:** Shows all 88 keys, numpad and cursor keys included, in the real HB-F1XV layout (with both SHIFT keys). A key is **red** while held, **green** once it has been pressed, and keeps the color of the real machine until it is pressed (gray letter keys, black for the others, yellow PAUSE). For F1–F5, HOME, INS, DEL, STOP and PAUSE, the button under the name changes color. `KEY:nn/88` shows how many keys have been checked.
  - The left and right SHIFT keys share the same signal inside the machine, so the program cannot tell which one was pressed. Both turn red while either is held; the first SHIFT press turns the left one green and the second press turns the right one green (press left, then right, once each). Together they count as one key.
- **Typed text area:** Characters you type appear at the bottom of the screen (SHIFT and CAPS aware; BS deletes, RETURN starts a new line). `LAST:` shows the name of the last key pressed.
- **Joypads:** Up / down / left / right and the A / B buttons on joystick ports 1 and 2 (`PAD:nn/12`). The A button is drawn on the right, like the pads of that era.
- **Sound:** Every press plays a PSG beep (each key has its own pitch).
- **Speed controller:** `SPEED` in the top panel shows the CPU speed as a percentage and a bar. Moving the slider toward slow lowers the number, and the bar turns yellow below 95%.
- **Rapid fire (REN-SHA TURBO):** `SPACEﾚﾝｼｬ:nn/s` shows presses per second for the SPACE key, and `Aﾚﾝｼｬ:nn/s` under each pad shows it for the A button. Turn rapid fire on and hold the button to see its rate.
  - The HB-F1XV's turbo only affects the pad's A button (not B), so no B rate is shown.
- **PAUSE key:** PAUSE halts the CPU in hardware, so the screen freezes while paused. Pause for 2 seconds or more and then resume: `PAUSE` on screen turns green and a beep plays (it is not part of the 88-key count).
- **LEDs:** The CAPS and KANA keys toggle the machine's LEDs, and the `CAP` / `ｶﾅ` lamps in the top panel light up red (the `POWER` lamp is just decoration).
- **Pass messages:** Each part shows its own pass when it is done. There is no mode to choose first, so people without joypads can stop once the keyboard has passed.
  - When all 88 keys (including the right SHIFT) are green, a green band in the text area says `ALL KEYS OK` and `KEY:88/88` turns green.
  - When up / down / left / right and A / B on JOY1 or JOY2 are all green, `JOY1 OK` / `JOY2 OK` appears (so a single pad can pass too).
  - When the keyboard and both pads have all passed, it says `ALL KEYS AND PADS OK` and `PAD:12/12` turns green.
  - A fanfare plays on the built-in FM sound (MSX-MUSIC). Models without FM sound (such as the HB-F1XD / F1XDmk2) play it on the PSG instead.
  - The band disappears and the text area comes back the next time you press a character key. PAUSE is not part of the pass.
- **Quit:** Hold CTRL+STOP for about a second to return to BASIC (the LEDs, screen mode and palette are restored).

## Usage

### From the disk image (DSK)

Copy `keychk.dsk` (720KB 2DD, from [Releases](https://github.com/MisoRamenMan/hbf1xv-keychecker/releases), or `build\keychk.dsk` if you build it yourself) to a floppy disk or load it on a MegaRAM disk, then boot. It starts automatically via `AUTOEXEC.BAS`.

### From files (Nextor, ESERAMair, etc.)

Put `KEYCHK.BIN` on a disk and run either of these in BASIC:

```
CLEAR 200,&H8FFF:BLOAD"KEYCHK.BIN",R
```

```
RUN"KEYCHK.BAS"
```

## How to check (example)

1. Set the speed controller to normal and start the program (the speed right after start is used as the 100% reference).
2. Press every key and check that it reaches `KEY:88/88` with every key green. A key that does not change color is not responding. A key that is red without being pressed is stuck.
3. Move the speed controller slider and check that the `SPEED` value drops.
4. Turn rapid fire on, hold SPACE, and check that `SPACEﾚﾝｼｬ` goes up (with rapid fire off, holding the key gives 0). Do the same for pad A.
5. Press PAUSE, wait 2 seconds or more (the PAUSE lamp lights), press it again to resume, and check that PAUSE on screen turns green.
6. Check that the CAPS and KANA keys turn their LEDs on and off.
7. Connect pads to joystick ports 1 / 2 and check up / down / left / right and A / B.

## How it works

- No interrupts are used (it runs with DI). It runs at 60 Hz by polling the VDP frame flag (S#0). The keyboard is read directly through the PPI (ports A9h / AAh), and the pads through PSG registers R#14 / R#15.
- **PAUSE:** PAUSE stops the CPU, so it cannot be read as a key. The MSX2 clock chip (RP5C01) keeps running, so the clock is read every frame; if it has advanced 2 seconds or more since the previous pass, the CPU must have been halted, and PAUSE is counted as working.
- **Speed:** Once every 16 frames it counts how many loop iterations fit in one frame. The highest count seen so far is 100%. The speed controller only slows the CPU (the VDP's 60 Hz stays the same), so slowing it lowers the count.
- **Rapid fire:** SPACE and pad A / B are sampled about 430 times per second while waiting and between drawing. A value is accepted when it is the same twice in a row (debounce), and the number of presses is shown once per second.
- The screen is SCREEN 5 (256×212, one color per pixel), drawn with VDP commands (LMMV to fill, LMMC for text, HMMM to scroll). This needs MSX2 or later (the whole F1 family is MSX2 / 2+).
- It only uses memory from 9000h (about 5.1KB) plus a work area. It never switches the memory mapper or slots itself (the FM sound search only reads through the BIOS RDSLT call), so it works as is with MegaRAM / mapper RAM setups and Nextor BASIC.
- **FM sound:** At start it looks for "OPLL" at 401Ch in every slot (the MSX-MUSIC signature). Built-in MSX-MUSIC ("APRL") is used as is; for an FM-PAC style cartridge, bit 0 of 7FF6h is set to enable its I/O. The fanfare is played through ports 7Ch / 7Dh.

## Build

```powershell
.\build.ps1
```

This creates `build\KEYCHK.BIN` and `build\keychk.dsk`. With `-Test`, it runs the program on a Z80 emulator to check it (feeding scripted key presses, pad input, 15/s rapid fire and a CTRL+STOP exit, and drawing the screen to `build\preview-*.png`).

```powershell
.\build.ps1 -Test
```

- `src/keychk.asm` … main program (for sjasmplus)
- `disk/AUTOEXEC.BAS` … auto start for the DSK
- `tools/sjasmplus/` … assembler (sjasmplus 1.24.1, BSD 3-Clause)
- `tools/make-dsk.ps1` … builds the 720KB DSK
- `tests/Emu.cs`, `tests/Z80.cs` … emulator checks (the preview uses a Windows font in place of the MSX font, so it looks slightly different from real hardware)

## License

MIT License ([LICENSE](LICENSE)). The bundled assembler sjasmplus is BSD 3-Clause ([THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)).
