// KEYCHK.BIN を Z80 エミュレータで動かして確認する。
//  - キー入力・ジョイパッド・連射 (SPACE を 15 回/秒でオンオフ) を台本どおりに与える
//  - 途中の画面を PNG に描き出す
//  - CTRL+STOP 長押しで BASIC に戻る (CHGMOD を呼んで RET する) ことを確かめる
//  usage: Emu.exe <KEYCHK.BIN> <出力フォルダ>
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Text;

public static class Emu
{
    static Z80 cpu = new Z80();
    static byte[] vram = new byte[0x20000];
    static int latch = -1;
    static byte[] vreg = new byte[64];
    static byte ppiC;
    static byte[] psg = new byte[16];
    static int psgSel;
    static byte[] keys = new byte[11];      // 押されている = 1
    static byte[] joy = new byte[2];         // bit0 上 1 下 2 左 3 右 4 A 5 B
    static long nextFrame;
    static int frame;
    static bool turbo, turboB;
    static int rtcSel, rtcExtra; static byte rtcMode = 8;
    static bool frameFlag;
    static bool chgmodCalled;
    static List<int> beeps = new List<int>();
    static bool hasFm = true;
    const int FmSlot = 2;                   // MSX-MUSIC ("APRLOPLL") があるスロット
    static byte[] palReg = new byte[32];    // パレット (R << 4 | B, G の順)
    static int palPtr;
    static int fmSel, fmKeyOns, psgFanNotes;
    static byte[] fmReg = new byte[64];
    const int FrameCycles = 24000;          // このエミュレータの Cycles は大まかなので目安
    const ushort Sentinel = 0xFFFE;
    static int failures;

    static void Check(bool ok, string what)
    {
        Console.WriteLine((ok ? "  ok   " : "  FAIL ") + what);
        if (!ok) failures++;
    }

    public static int Main(string[] args)
    {
        byte[] bin = File.ReadAllBytes(args[0]);
        string outDir = args[1];
        hasFm = !(args.Length > 2 && args[2] == "nofm");
        string sfx = hasFm ? "" : "-nofm";
        int start = bin[1] | bin[2] << 8, end = bin[3] | bin[4] << 8, exec = bin[5] | bin[6] << 8;
        Array.Copy(bin, 7, cpu.Mem, start, bin.Length - 7);
        Console.WriteLine("KEYCHK.BIN: {0:X4}-{1:X4} exec {2:X4} ({3} bytes)", start, end, exec, bin.Length - 7);
        MakeFont(0x1BBF);
        cpu.Mem[0x0004] = 0xBF; cpu.Mem[0x0005] = 0x1B;
        cpu.Mem[0xFCAF] = 1;   // SCRMOD
        cpu.Mem[0xFFE7] = 0x08; cpu.Mem[0xFFE8] = 0x02; // RG8SAV, RG9SAV
        cpu.In = In; cpu.Out = Out; cpu.Trap = Bios;
        cpu.SP = 0xF000;
        cpu.Push(Sentinel);
        cpu.PC = (ushort)exec;
        psg[15] = 0x8F;

        // 台本: フレーム -> 動作
        int pauseBefore = -1;
        var script = new SortedDictionary<int, Action>();
        int f = 20;
        Action<int, int, int> tap = (row, bit, len) => { int r = row, b = bit; script[f] = () => keys[r] |= (byte)b; script[f + len] = () => keys[r] &= (byte)~b; f += len + 3; };
        // "Hi MSX" + RETURN を入力: SHIFT+H, i, SPACE, SHIFT+M, SHIFT+S, SHIFT+X
        script[f] = () => keys[6] |= 1; f += 2; tap(3, 0x20, 3); script[f] = () => keys[6] &= 0xFE; f += 2;
        int afterShift1 = f;
        tap(3, 0x40, 3);
        tap(8, 0x01, 3);
        script[f] = () => keys[6] |= 1; f += 2; tap(4, 0x04, 3); tap(5, 0x01, 3); tap(5, 0x20, 3); script[f] = () => keys[6] &= 0xFE; f += 2;
        tap(7, 0x80, 3);
        tap(0, 0x02, 3); tap(0, 0x04, 3); tap(0, 0x08, 3);
        tap(7, 0x20, 3);   // BS
        tap(6, 0x08, 3);   // CAPS
        tap(3, 0x08, 3);   // f -> CAPS で F
        tap(10, 0x04, 3);  // テンキー 7
        tap(9, 0x02, 3);   // テンキー +
        // パッド
        script[f] = () => joy[0] = 0x11; f += 5; script[f] = () => joy[0] = 0; f += 3;
        script[f] = () => joy[1] = 0x2A; f += 5; script[f] = () => joy[1] = 0; f += 3;
        // 連射: SPACE を 15 回/秒で 130 フレーム、続いて JOY1 の B を 15 回/秒で 130 フレーム
        int turboStart = f;
        script[f] = () => turbo = true; f += 130; script[f] = () => { turbo = false; keys[8] &= 0xFE; }; f += 5;
        int turboBStart = f;
        script[f] = () => turboB = true; f += 130; script[f] = () => { turboB = false; joy[0] = 0; }; f += 5;
        int holdFrame = f;
        script[f] = () => keys[3] |= 0x02;    // D を押したまま (画面の確認用)
        f += 10;
        int shotFrame = f;
        script[f + 1] = () => keys[3] &= unchecked((byte)~0x02);
        f += 5;
        int pauseFrame = f;
        string textMid = null; int kbdMid = -1, padMid = -1, passMid = -1;
        script[f] = () =>
        {
            pauseBefore = cpu.Mem[Sym("pause_seen")]; rtcExtra += 5;    // CPU が 5 秒止まったことにする
            textMid = Encoding.ASCII.GetString(cpu.Mem, Sym("text_buf"), 42 * 2);
            kbdMid = cpu.Mem[Sym("cnt_kbd")]; padMid = cpu.Mem[Sym("cnt_pad")]; passMid = cpu.Mem[Sym("pass_st")];
        };
        f += 10;
        // 合格: キーボードを全部押す (keytab の順。右 SHIFT は左と同じなので飛ばす)
        int kt = Sym("keytab");
        for (int i = 0; i < 89; i++)
        {
            int e = kt + i * 13;
            if ((cpu.Mem[e + 12] & 1) != 0) continue;
            tap(cpu.Mem[e + 4], cpu.Mem[e + 5], 3);
        }
        f += 10;
        int kbdPassFrame = f;
        int passAfterKbd = -1, bannerAfterKbd = -1, keyOnsAfterKbd = -1, psgAfterKbd = -1;
        script[f] = () => { passAfterKbd = cpu.Mem[Sym("pass_st")]; bannerAfterKbd = cpu.Mem[Sym("banner_on")]; keyOnsAfterKbd = fmKeyOns; psgAfterKbd = psgFanNotes; };
        f += 2;
        // パッド: JOY1 の 6 つ、続いて JOY2 の 6 つ
        int passAfterJoy1 = -1;
        for (int p = 0; p < 2; p++)
        {
            for (int b = 0; b < 6; b++) { int pp = p, bb = b; script[f] = () => joy[pp] = (byte)(1 << bb); script[f + 3] = () => joy[pp] = 0; f += 6; }
            f += 4;
            if (p == 0) script[f] = () => passAfterJoy1 = cpu.Mem[Sym("pass_st")];
            f += 2;
        }
        f += 120;       // ファンファーレが終わるまで
        int allPassFrame = f;
        int passAll = -1, bannerAll = -1, fanPtrEnd = -1;
        script[f] = () => { passAll = cpu.Mem[Sym("pass_st")]; bannerAll = cpu.Mem[Sym("banner_on")]; fanPtrEnd = cpu.Mem[Sym("fan_ptr")] | cpu.Mem[Sym("fan_ptr") + 1]; };
        f += 2;
        // 帯が出ているところで文字を打つと帯が消える
        int typedAfter = f;
        tap(2, 0x40, 3);    // A
        f += 4;
        int bannerAfterType = -1; string textAfter = null;
        script[f] = () => { bannerAfterType = cpu.Mem[Sym("banner_on")]; textAfter = Encoding.ASCII.GetString(cpu.Mem, Sym("text_buf"), 42); };
        f += 4;
        int exitFrame = f;
        script[f] = () => { keys[6] |= 0x02; keys[7] |= 0x10; };
        script[f + 50] = () => { keys[6] &= 0xFD; keys[7] &= 0xEF; };

        long steps = 0;
        int lastFrame = -1;
        int rateAtTurbo = -1, rateB = -1;
        int rightAfter1 = -1;
        int baseFrame = -1;
        while (cpu.PC != Sentinel)
        {
            if (cpu.Halted) { Console.WriteLine("HALT"); return 1; }
            if (baseFrame < 0 && cpu.PC == Sym("main_loop")) { baseFrame = frame; Render(Path.Combine(outDir, "preview-start.png")); }
            cpu.Step();
            if (cpu.Cycles >= nextFrame)
            {
                nextFrame += FrameCycles; frame++; frameFlag = true;
                if (turbo) { if ((frame / 2) % 2 == 0) keys[8] |= 1; else keys[8] &= 0xFE; }
                if (turboB) { joy[0] = (byte)((frame / 2) % 2 == 0 ? 0x10 : 0); }
            }
            if (++steps > 400000000) { Console.WriteLine("timeout PC=" + cpu.PC.ToString("X4")); return 1; }
            if (frame != lastFrame)
            {
                lastFrame = frame;
                Action a;
                if (baseFrame >= 0 && frame - baseFrame == afterShift1) rightAfter1 = cpu.Mem[Sym("keystate") + 63];
                if (baseFrame >= 0 && script.TryGetValue(frame - baseFrame, out a)) a();
                if (baseFrame >= 0 && frame - baseFrame == shotFrame && hasFm) Render(Path.Combine(outDir, "preview-used.png"));
                if (baseFrame >= 0 && frame - baseFrame == kbdPassFrame + 1) Render(Path.Combine(outDir, "preview-kbdpass" + sfx + ".png"));
                if (baseFrame >= 0 && frame - baseFrame == allPassFrame + 1) Render(Path.Combine(outDir, "preview-allpass" + sfx + ".png"));
                if (baseFrame >= 0 && frame - baseFrame > turboStart && frame - baseFrame < turboStart + 140) rateAtTurbo = Math.Max(rateAtTurbo, cpu.Mem[Sym("rf_cnt")]);
                if (baseFrame >= 0 && frame - baseFrame > turboBStart && frame - baseFrame < turboBStart + 140) rateB = Math.Max(rateB, cpu.Mem[Sym("rf_cnt") + 1]);
                if (baseFrame >= 0 && frame - baseFrame > exitFrame + 400) { Console.WriteLine("did not exit"); return 1; }
            }
        }
        Console.WriteLine("exited at frame {0} ({1} steps)", frame, steps);

        // 確認
        string text = textMid;
        Console.WriteLine("text line0: [" + text.Substring(0, 42).TrimEnd() + "]");
        Console.WriteLine("text line1: [" + text.Substring(42).TrimEnd() + "]");
        Check(text.Substring(0, 42).TrimEnd() == "Hi MSX", "入力欄 1 行目 = \"Hi MSX\"");
        Check(text.Substring(42).StartsWith("12F7+ "), "入力欄 2 行目 = \"12F7+\" + 連射の SPACE (BS・CAPS・テンキー)");
        int kbd = kbdMid, pad = padMid;
        Console.WriteLine("tested keys {0}, pad {1}", kbd, pad);
        Check(passMid == 0, "途中ではまだ合格にならない (" + passMid + ")");
        Check(passAfterKbd == 1, "88 キー全部でキーボード合格 (pass_st=" + passAfterKbd + ")");
        Check(bannerAfterKbd == 1, "キーボード合格で入力欄に帯を出す");
        if (hasFm) Check(keyOnsAfterKbd > 0, "FM 音源でファンファーレ (key on " + keyOnsAfterKbd + " 回)");
        else Check(psgAfterKbd > 0 && fmKeyOns == 0, "FM がないときは PSG でファンファーレ (" + psgAfterKbd + " 音, FM " + fmKeyOns + ")");
        Check(passAfterJoy1 == 3, "JOY1 の 6 つで JOY1 合格 (pass_st=" + passAfterJoy1 + ")");
        Check(passAll == 15, "JOY2 も終わると全部合格 (pass_st=" + passAll + ")");
        Check(bannerAll == 1 && fanPtrEnd == 0, "全部合格の帯が出て、ファンファーレは鳴り終わる");
        Check(bannerAfterType == 0 && textAfter.TrimEnd() == "a", "文字を打つと帯が消えて入力欄に戻る ([" + (textAfter ?? "").TrimEnd() + "])");
        if (hasFm) Check(fmReg[0x20] == (fmReg[0x20] & 0xEF) && fmReg[0x21] == (fmReg[0x21] & 0xEF), "終了時に FM の音を止める");
        Check(kbd == 17, "確認済みキー数 17 (SHIFT H I SPACE M S X RET 1 2 3 BS CAPS F テンキー7 + D。右 SHIFT は数えない)");
        Console.Write("pad states:"); for (int i = 0; i < 12; i++) Console.Write(" " + cpu.Mem[Sym("keystate") + 89 + i]); Console.WriteLine(" cnt_pad=" + cpu.Mem[Sym("cnt_pad")]);
        Check(pad == 5, "確認済みパッド数 5 (1:上 A / 2:下 右 B)");
        Check(rateB >= 13 && rateB <= 17, "JOY1 A の連射 15 回/秒を数える (" + rateB + ")");
        Check(rightAfter1 == 0, "1 回目の SHIFT のあと右 SHIFT はまだ灰色 (" + rightAfter1 + ")");
        Check(cpu.Mem[Sym("keystate") + 63] == 1, "右 SHIFT は 2 回目の SHIFT で確認済みになる");
        Check(pauseBefore == 0, "PAUSE を押す前は PAUSE キーは灰色 (" + pauseBefore + ")");
        Check(cpu.Mem[Sym("pause_seen")] == 1, "CPU が 5 秒止まったら PAUSE キーが緑になる");
        Check(rtcMode == 8, "時計 IC のモードレジスタを元に戻す");
        Check(chgmodCalled, "終了時に CHGMOD で画面を戻す");
        Check(PalRgb(4) == 0x117 && PalRgb(9) == 0x733 && PalRgb(10) == 0x661 && PalRgb(11) == 0x664, "終了時にパレットを標準の色に戻す");
        Check(ppiC == 0, "終了時に CAPS LED を元に戻す");
        Check(beeps.Count > 20, "押すたびに音 (" + beeps.Count + " 回)");
        int spd = cpu.Mem[Sym("spd_pct")];
        Check(spd > 0 && spd <= 100, "速さの表示 " + spd + "%");
        Check(rateAtTurbo >= 13 && rateAtTurbo <= 17, "連射 15 回/秒を数える (" + rateAtTurbo + ")");
        return failures == 0 ? 0 : 1;
    }

    static Dictionary<string, int> syms;
    static int Sym(string name)
    {
        if (syms == null)
        {
            syms = new Dictionary<string, int>();
            foreach (var line in File.ReadAllLines("build/keychk.sym"))
            {
                var m = System.Text.RegularExpressions.Regex.Match(line, @"^(\S+?):?\s+EQU\s+0x([0-9A-Fa-f]+)");
                if (m.Success) syms[m.Groups[1].Value] = Convert.ToInt32(m.Groups[2].Value, 16);
            }
        }
        return syms[name];
    }

    static byte In(byte p)
    {
        switch (p)
        {
            case 0x99:
                latch = -1;
                if ((vreg[15] & 15) == 2) return 0x80;          // TR=1, CE=0 (コマンドはすぐ終わる)
                if ((vreg[15] & 15) == 0) { if (frameFlag) { frameFlag = false; return 0x80; } return 0; }
                return 0;
            case 0xA9:
                {
                    int row = ppiC & 15;
                    return row < 11 ? (byte)~keys[row] : (byte)0xFF;
                }
            case 0xAA: return ppiC;
            case 0xB5:
                {
                    if (rtcSel == 13) return rtcMode;
                    int t = frame / 60 + rtcExtra + 3595;   // 59 分 55 秒から始めて「時」の繰り上がりも通す
                    int s = t % 60, m = (t / 60) % 60;
                    switch (rtcSel) { case 0: return (byte)(s % 10); case 1: return (byte)(s / 10); case 2: return (byte)(m % 10); case 3: return (byte)(m / 10); }
                    return 0;
                }
            case 0xA2:
                if (psgSel == 14) return (byte)(~joy[(psg[15] & 0x40) != 0 ? 1 : 0] & 0x3F | 0x40);
                return psg[psgSel];
        }
        return 0xFF;
    }

    static void Out(byte p, byte v)
    {
        switch (p)
        {
            case 0x99:
                if (latch < 0) { latch = v; break; }
                if ((v & 0x80) != 0) SetReg(v & 0x3F, (byte)latch);
                latch = -1;
                break;
            case 0x9A: palReg[palPtr++ & 31] = v; break;
            case 0x9B:
                {
                    int r = vreg[17] & 0x3F;
                    if (r != 17) SetReg(r, v);
                    if ((vreg[17] & 0x80) == 0) vreg[17] = (byte)((r + 1) & 0x3F);
                    break;
                }
            case 0xAA: ppiC = v; break;
            case 0xB4: rtcSel = v & 15; break;
            case 0xB5: if (rtcSel == 13) rtcMode = (byte)(v & 15); break;
            case 0xA0: psgSel = v & 15; break;
            case 0xA1:
                psg[psgSel] = v;
                if (psgSel == 8 && v == 13) beeps.Add(psg[0] | psg[1] << 8);
                if (psgSel == 3) psgFanNotes++;
                break;
            case 0x7C: if (hasFm) fmSel = v & 63; break;
            case 0x7D:
                if (!hasFm) break;
                fmReg[fmSel] = v;
                if (fmSel >= 0x20 && fmSel <= 0x28 && (v & 0x10) != 0) fmKeyOns++;
                break;
        }
    }

    // VDP コマンド (LMMV / LMMC / HMMM / HMMV) を SCREEN 5 として即座に行う
    static int lmmcLeft, lmmcX, lmmcY, lmmcI;
    static int R16(int r, int mask) { return (vreg[r] | vreg[r + 1] << 8) & mask; }
    static void PSet(int x, int y, int c)
    {
        int a = (y * 128 + (x >> 1)) & 0x1FFFF;
        if ((x & 1) == 0) vram[a] = (byte)((vram[a] & 0x0F) | (c & 15) << 4); else vram[a] = (byte)((vram[a] & 0xF0) | (c & 15));
    }
    static void SetReg(int r, byte v)
    {
        vreg[r] = v;
        if (r == 16) palPtr = (v & 15) * 2;
        if (r == 44 && lmmcLeft > 0)
        {
            int nx = R16(40, 511); if (nx == 0) nx = 512;
            PSet(lmmcX + lmmcI % nx, lmmcY + lmmcI / nx, v); lmmcI++; lmmcLeft--;
        }
        if (r != 46) return;
        int dx = R16(36, 511), dy = R16(38, 1023), w = R16(40, 511), h = R16(42, 1023);
        if (w == 0) w = 512; if (h == 0) h = 1024;
        switch (v >> 4)
        {
            case 0x8: for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) PSet(dx + x, dy + y, vreg[44]); break;
            case 0xC: for (int y = 0; y < h; y++) for (int x = 0; x < w; x += 2) vram[((dy + y) * 128 + ((dx + x) >> 1)) & 0x1FFFF] = vreg[44]; break;
            case 0xD:
                {
                    int sx = R16(32, 511), sy = R16(34, 1023);
                    for (int y = 0; y < h; y++) for (int x = 0; x < w; x += 2)
                        vram[((dy + y) * 128 + ((dx + x) >> 1)) & 0x1FFFF] = vram[((sy + y) * 128 + ((sx + x) >> 1)) & 0x1FFFF];
                    break;
                }
            case 0xB:
                lmmcX = dx; lmmcY = dy; lmmcI = 0; lmmcLeft = w * h;
                PSet(dx, dy, vreg[44]); lmmcI = 1; lmmcLeft--;
                break;
            default: throw new Exception("unsupported VDP command " + v.ToString("X2"));
        }
    }

    static bool Bios(ushort pc)
    {
        if (pc >= 0x0100) return false;
        switch (pc)
        {
            case 0x005F:   // CHGMOD
                if (cpu.A == 5) { cpu.Mem[0xFCAF] = 5; Array.Clear(vram, 0, vram.Length); }
                else chgmodCalled = true;
                break;
            case 0x0156: break;
            case 0x000C:   // RDSLT: スロット A の HL を読む
                {
                    int a = cpu.HL - 0x4018;
                    cpu.A = (hasFm && cpu.A == FmSlot && a >= 0 && a < 8) ? (byte)"APRLOPLL"[a] : (byte)0xFF;
                    break;
                }
            case 0x0014: throw new Exception("WRSLT は内蔵 MSX-MUSIC では呼ばないはず");
            default: throw new Exception("unexpected BIOS call " + pc.ToString("X4"));
        }
        cpu.PC = cpu.Pop();
        return true;
    }

    static int PalRgb(int i) { return (palReg[i * 2] >> 4) << 8 | (palReg[i * 2 + 1] & 15) << 4 | palReg[i * 2] & 15; }
    static Color PalColor(int i)
    {
        int c = PalRgb(i & 15);
        return Color.FromArgb(((c >> 8) & 7) * 255 / 7, ((c >> 4) & 7) * 255 / 7, (c & 7) * 255 / 7);
    }

    static void Render(string file)
    {
        const int scale = 3, border = 8;
        using (var bmp = new Bitmap((256 + border * 2) * scale, (212 + border * 2) * scale))
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(PalColor(vreg[7] & 15));
            for (int y = 0; y < 212; y++)
                for (int x = 0; x < 256; x++)
                {
                    int b = vram[y * 128 + (x >> 1)];
                    int c = (x & 1) == 0 ? b >> 4 : b & 15;
                    using (var br = new SolidBrush(PalColor(c)))
                        g.FillRectangle(br, (x + border) * scale, (y + border) * scale, scale, scale);
                }
            bmp.Save(file, ImageFormat.Png);
        }
        Console.WriteLine("wrote " + file);
    }

    // BIOS フォントの代わり (英数字は Consolas、半角カナは MS Gothic)。左 6 ドットに収める
    static void MakeFont(int addr)
    {
        using (var bmp = new Bitmap(8, 8))
        using (var g = Graphics.FromImage(bmp))
        using (var font = new Font("Consolas", 8f, FontStyle.Regular, GraphicsUnit.Pixel))
        using (var kfont = new Font("MS Gothic", 8f, FontStyle.Regular, GraphicsUnit.Pixel))
        {
            g.TextRenderingHint = TextRenderingHint.SingleBitPerPixelGridFit;
            for (int ch = 32; ch < 0xE0; ch++)
            {
                if (ch >= 0x80 && ch < 0xA1) continue;
                string s = ch < 0x80 ? ((char)ch).ToString() : ((char)(0xFF61 + ch - 0xA1)).ToString();
                if (ch == 0x5C) s = "¥";
                g.Clear(Color.Black);
                g.DrawString(s, ch < 0x80 ? font : kfont, Brushes.White, -1, -1);
                for (int y = 0; y < 8; y++)
                {
                    int b = 0;
                    for (int x = 0; x < 6; x++) if (bmp.GetPixel(x, y).R > 128) b |= 0x80 >> x;
                    cpu.Mem[addr + ch * 8 + y] = (byte)b;
                }
            }
        }
    }
}
