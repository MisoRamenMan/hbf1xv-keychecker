; ===========================================================================
;  KEYCHK.BIN  -  HB-F1XV KEYチェッカー
;
;  Sony HB-F1XV (と HB-F1XD / F1XDJ / F1XDmk2 / F1II などの F1 ファミリー) 向けの
;  キーボード・ジョイパッド入力チェッカー。
;
;   - HB-F1XV の実機どおりのキー配置 (テンキー・カーソルキー・左右の SHIFT も)。
;     押すと赤、押したことのあるキーは緑。押したキーの文字を下の欄に表示
;   - ジョイポート 1 / 2 のゲームパッド (上下左右・A・B)
;   - 押すたびに PSG で音 (キーごとに音程が違う)
;   - スピードコントローラー: 1 フレームあたりに回せたループ回数から CPU の速さを %
;   - 連射: SPACE とパッドの A / B が 1 秒に何回押されたかを表示
;   - CAPS / かな キーで本体の LED を切り替える (LED の確認)
;   - CTRL+STOP を押し続けると終了して BASIC に戻る
;
;  起動 (Disk BASIC / Nextor の BASIC):
;     CLEAR 200,&H8FFF : BLOAD "KEYCHK.BIN",R
;
;  画面は SCREEN 5 (256x212, 1 ドットごとに色) で、描画は VDP コマンド
;  (LMMV で塗る / LMMC で文字 / HMMM でスクロール)。MSX2 以降で動く。
;  パレットを HB-F1XV の本体風の色に変え、終了時に標準の色に戻す。
;  割り込みは使わず (DI のまま)、VDP の S#0 フレームフラグを見て 60 回/秒で回す。
;  メモリマッパーやスロットは触らない (BASIC の状態のまま動く)。
; ===========================================================================

CHGMOD      equ 005Fh
KILBUF      equ 0156h
CGTABL      equ 0004h
RG8SAV      equ 0FFE7h
RG9SAV      equ 0FFE8h
CAPST       equ 0FCABh
SCRMOD      equ 0FCAFh
RDSLT       equ 000Ch
WRSLT       equ 0014h
EXPTBL      equ 0FCC1h

NKBD        equ 89          ; キーボードの項目数 (右 SHIFT を含む)
NKEYS       equ NKBD + 12   ; + パッド 6x2
KBD_TOTAL   equ 88          ; キーボードのキーの数 (行 0-10 の全ビット)
ENTSZ       equ 13          ; keytab の 1 項目の大きさ

; keytab の項目
K_X         equ 0           ; 左端 (ドット)
K_W         equ 1           ; 幅
K_Y         equ 2           ; 上端
K_H         equ 3           ; 高さ
K_SRC       equ 4           ; cur_state の何番目か (0-10 キー行, 11 = JOY1, 12 = JOY2)
K_MASK      equ 5           ; ビット
K_CN        equ 6           ; 文字 (SHIFT なし)  0 = なし
K_CS        equ 7           ; 文字 (SHIFT あり)
K_PER       equ 8           ; 音程 (PSG の周期)
K_LBL       equ 10          ; 表示名 (256 未満ならその 1 文字)
K_FLG       equ 12          ; bit0 = 同じキーの 2 つ目 (右 SHIFT。数えない)
                            ; bit2 = 灰色の文字キー / bit3 = 名前の下に細長いボタン / bit4 = 黄色 (PAUSE)

; 色番号 (パレットは xv_pal で本体風に変える)
C_BLACK     equ 1
C_LGREEN    equ 3
C_SCREEN    equ 4           ; 本体の濃い灰色
C_LAMP      equ 6           ; 消えているランプ
C_CYAN      equ 7
C_RED       equ 8
C_KEYBG     equ 9           ; 黒いキーと上のパネル
C_YELLOW    equ 10          ; PAUSE
C_LETTER    equ 11          ; 文字キーの灰色
C_LINE      equ 12          ; パネルのふち
C_GRAY      equ 14
C_WHITE     equ 15

; 画面の位置
PANEL_Y     equ 10          ; 上のパネル (速さ・連射・ランプ)
PANEL_H     equ 20
PANEL_Y1    equ 12
PANEL_Y2    equ 21
LAMP_Y      equ 23
R0          equ 32          ; F キーの段 (名前 + 細長いボタン)
R1          equ 50          ; キーの段 (15 ドットおき, 高さ 14)
R2          equ 65
R3          equ 80
R4          equ 95
R5          equ 110
T1          equ 35          ; テンキーの段 (1 段目は F キーの高さ)
T2          equ 50
T3          equ 65
T4          equ 80
CUR_Y       equ 98          ; カーソルキー
KEY_H       equ 14
PILL_H      equ 15
PADY        equ 134
STAT1_Y     equ 174
TEXT_TOP    equ 185
TEXT_Y      equ 187
TEXT_X      equ 2
TEXT_COLS   equ 42
TEXT_LINES  equ 3
BAR_X       equ 39
BAR_W       equ 64
BAR_LOW     equ 95          ; これより遅いと棒を黄色にする (%)

SPD_INIT    equ 600         ; 速さ 100% の初期値。実際に測った最大値で置き換わる (計算上は約 845)
SPD_LIMIT   equ 1200        ; これより多いのはフレームの読み落としとみなす

        org     9000h - 7
        output  "build/KEYCHK.BIN"
        db      0FEh
        dw      9000h
        dw      prog_end - 1
        dw      start

; ###########################################################################
start:
        ld      (save_sp),sp
        ld      hl,var_start
        ld      de,var_start + 1
        ld      bc,var_end - var_start - 1
        ld      (hl),0
        ldir
        ld      hl,text_buf
        ld      de,text_buf + 1
        ld      bc,TEXT_COLS * TEXT_LINES - 1
        ld      (hl),' '
        ldir
        ld      a,0FFh
        ld      (last_idx),a

        ld      a,(SCRMOD)
        ld      (orig_mode),a
        ld      a,(CAPST)
        or      a
        jr      z,.c0
        ld      a,0FFh
.c0:    ld      (caps_on),a
        ld      a,5
        call    CHGMOD
        di
        in      a,(0AAh)
        ld      (orig_aa),a
        ld      a,15
        out     (0A0h),a
        in      a,(0A2h)
        ld      (orig_r15),a
        ld      (r15_base),a
        cpl
        rlca
        and     1
        neg
        ld      (kana_on),a     ; bit7 = 0 なら かな LED 点灯
        call    calc_r15
        call    detect_fm       ; FM 音源 (MSX-MUSIC) があれば合格の音に使う

        ld      a,(RG8SAV)
        or      02h             ; スプライトを止める (VDP コマンドも少し速くなる)
        ld      b,a
        ld      c,8
        call    wrvdp
        ld      a,(RG9SAV)
        or      80h             ; 212 ライン
        ld      b,a
        ld      c,9
        call    wrvdp
        ld      hl,xv_pal
        call    set_pal
        ld      b,C_SCREEN      ; 周辺色
        ld      c,7
        call    wrvdp
        xor     a
        ld      b,a
        ld      c,15
        call    wrvdp

        call    draw_static
        call    draw_counts

        ld      a,8
        ld      e,0
        call    wrpsg
        ld      a,7
        ld      e,0B8h          ; トーン A/B/C (A = キーの音, B/C = FM がないときの合格の音)。ポート A 入力 / B 出力
        call    wrpsg

        ld      hl,SPD_INIT
        ld      (spd_base),hl
        call    read_rtc
        ld      (rtc_prev),hl

; ---------------------------------------------------------------------------
main_loop:
        call    spin_frame              ; フレームの頭に合わせる
        ld      hl,mframe
        inc     (hl)
        ld      a,(hl)
        and     15
        jr      nz,.work
        call    spin_frame              ; 前の処理が長引いていても確実にフレームの頭に揃える
        call    spin_frame              ; 16 フレームに 1 回、丸ごと 1 フレーム回して速さを測る
        call    update_speed
.work:
        call    scan_inputs
        call    process_keys
        call    check_pass
        call    sound_tick
        call    fan_tick
        call    check_pause
        ld      a,(need_counts)
        or      a
        call    nz,draw_counts
        call    check_exit
        jp      c,do_exit
        ld      a,(vfr)
        cp      60
        jr      c,main_loop
        xor     a
        ld      (vfr),a
        call    update_rates
        jr      main_loop

; ---------------------------------------------------------------------------
;  終了: CTRL / STOP を離すまで待ってから BASIC に戻る
do_exit:
.w:     call    scan_inputs
        ld      a,(cur_state + 7)
        and     10h
        jr      nz,.w
        ld      a,(cur_state + 6)
        and     02h
        jr      nz,.w
        call    vdp_wait
        call    fan_stop
        ld      a,8
        ld      e,0
        call    wrpsg
        ld      a,7
        ld      e,0B8h
        call    wrpsg
        ld      a,(orig_r15)
        ld      e,a
        ld      a,15
        call    wrpsg
        ld      a,(orig_aa)
        out     (0AAh),a
        ld      a,(RG8SAV)
        ld      b,a
        ld      c,8
        call    wrvdp
        ld      a,(orig_mode)
        call    CHGMOD
        di
        ld      hl,std_pal
        call    set_pal
        call    KILBUF
        ei
        ld      sp,(save_sp)
        ret

; CTRL+STOP を 40 フレーム押し続けたら Cy=1
check_exit:
        ld      a,(cur_state + 6)
        and     02h
        jr      z,.no
        ld      a,(cur_state + 7)
        and     10h
        jr      z,.no
        ld      a,(exit_cnt)
        inc     a
        ld      (exit_cnt),a
        cp      40
        ccf
        ret
.no:    xor     a
        ld      (exit_cnt),a
        ret                     ; Cy=0

; ---------------------------------------------------------------------------
;  フレームフラグが立つまで回る。回った数 -> spin_cnt。合間に連射を読む
spin_frame:
        call    sample_rapid
        ld      hl,0
.l:     inc     hl
        ld      a,l
        and     31
        call    z,sample_rapid
        in      a,(99h)
        rlca
        jr      nc,.l
        ld      (spin_cnt),hl
        ld      a,(vfr)
        inc     a
        ld      (vfr),a
        ret

; SPACE / JOY1 A,B / JOY2 A,B を読み、押された回数を数える
; (同じ値が 2 回続いたら確定 = チャタリング除け)
sample_rapid:
        push    hl
        in      a,(0AAh)
        and     0F0h
        or      8               ; SPACE の行
        out     (0AAh),a
        in      a,(0A9h)
        cpl
        and     01h
        ld      c,a
        ld      a,15
        out     (0A0h),a
        ld      a,(r15_j1)
        out     (0A1h),a
        ld      a,14
        out     (0A0h),a
        in      a,(0A2h)
        cpl
        and     10h             ; A ボタンだけ (B には連射が効かない)
        rrca
        rrca
        rrca
        or      c
        ld      c,a
        ld      a,15
        out     (0A0h),a
        ld      a,(r15_j2)
        out     (0A1h),a
        ld      a,14
        out     (0A0h),a
        in      a,(0A2h)
        cpl
        and     10h
        rrca
        rrca
        or      c
        ld      c,a
        ld      a,(rf_raw)
        cp      c
        ld      a,c
        ld      (rf_raw),a
        jr      nz,.done
        ld      a,(rf_deb)
        cpl
        and     c
        ld      b,a             ; 新しく押されたもの
        ld      a,c
        ld      (rf_deb),a
        ld      a,b
        or      a
        jr      z,.done
        ld      hl,rf_cnt
        ld      b,3
.b:     rrca
        jr      nc,.n
        inc     (hl)
.n:     inc     hl
        djnz    .b
.done:  pop     hl
        ret

; ---------------------------------------------------------------------------
;  キーボード行 0-10 と JOY1 / JOY2 を読む (押されている = 1)
scan_inputs:
        ld      hl,cur_state
        in      a,(0AAh)
        and     0F0h
        ld      c,a
        ld      b,0
.r:     ld      a,c
        or      b
        out     (0AAh),a
        in      a,(0A9h)
        cpl
        ld      (hl),a
        inc     hl
        inc     b
        ld      a,b
        cp      11
        jr      nz,.r
        ld      a,15
        out     (0A0h),a
        ld      a,(r15_j1)
        out     (0A1h),a
        ld      a,14
        out     (0A0h),a
        in      a,(0A2h)
        cpl
        and     3Fh
        ld      (hl),a
        inc     hl
        ld      a,15
        out     (0A0h),a
        ld      a,(r15_j2)
        out     (0A1h),a
        ld      a,14
        out     (0A0h),a
        in      a,(0A2h)
        cpl
        and     3Fh
        ld      (hl),a
        ret

; PSG R#15 の値: JOY1 用 / JOY2 用 (bit7 = かな LED はそのまま)
calc_r15:
        ld      a,(r15_base)
        and     0BFh
        or      03h
        ld      (r15_j1),a
        ld      a,(r15_base)
        or      4Ch
        ld      (r15_j2),a
        ret

; ---------------------------------------------------------------------------
;  キーの状態を更新 (0 = 未確認 / 1 = 確認済み / 2 = 押されている)
process_keys:
        ld      ix,keytab
        ld      iy,keystate
        ld      b,NKEYS
        ld      c,0
.l:     push    bc
        ld      a,c
        and     7
        call    z,sample_rapid
        ld      e,(ix + K_SRC)
        ld      d,0
        ld      hl,cur_state
        add     hl,de
        ld      a,(hl)
        and     (ix + K_MASK)
        jr      z,.up
        ld      a,(iy + 0)
        cp      2
        jr      z,.next
        ld      (old_st),a
        ld      (iy + 0),2
        ld      a,2
        call    color_key
        pop     bc
        push    bc
        ld      a,c
        call    on_press
        jr      .next
.up:    ld      a,(iy + 0)
        cp      2
        jr      nz,.next
        ld      a,1
        bit     0,(ix + K_FLG)  ; 右 SHIFT は 2 回目の SHIFT から緑にする
        jr      z,.set
        ld      a,(shift_cnt)
        cp      2
        ld      a,0
        jr      c,.set
        inc     a
.set:   ld      (iy + 0),a
        call    color_key
.next:  ld      de,ENTSZ
        add     ix,de
        inc     iy
        pop     bc
        inc     c
        djnz    .l
        ret

; 押された瞬間: A = 番号, IX = keytab の項目
on_press:
        bit     0,(ix + K_FLG)
        ret     nz              ; 右 SHIFT は左 SHIFT と同じキー (色だけ変える)
        ld      (press_idx),a
        ld      a,(old_st)
        or      a
        jr      nz,.nt
        ld      a,(press_idx)
        cp      NKBD
        ld      hl,cnt_kbd
        jr      c,.k
        ld      hl,cnt_pad
.k:     inc     (hl)
        ld      a,1
        ld      (need_counts),a
.nt:    ld      l,(ix + K_PER)
        ld      h,(ix + K_PER + 1)
        call    beep
        call    draw_last
        ld      a,(press_idx)
        cp      NKBD
        ret     nc
        ld      a,(ix + K_SRC)
        cp      6
        jr      nz,.chr
        ld      a,(ix + K_MASK)
        cp      08h             ; CAPS
        jr      nz,.kana
        ld      a,(caps_on)
        cpl
        ld      (caps_on),a
        in      a,(0AAh)
        xor     40h
        out     (0AAh),a
        jp      draw_leds
.kana:  cp      01h             ; SHIFT: 押した回数 (左右の区別はできないので、1 回目 = 左・2 回目 = 右として緑にする)
        jr      nz,.kn2
        ld      a,(shift_cnt)
        cp      2
        ret     nc
        inc     a
        ld      (shift_cnt),a
        ret
.kn2:   cp      10h
        ret     nz
        ld      a,(kana_on)
        cpl
        ld      (kana_on),a
        ld      a,(r15_base)
        xor     80h
        ld      (r15_base),a
        ld      e,a
        ld      a,15
        call    wrpsg
        call    calc_r15
        jp      draw_leds
.chr:   ld      c,(ix + K_CN)
        ld      a,(cur_state + 6)
        and     01h             ; SHIFT
        jr      z,.ns
        ld      c,(ix + K_CS)
.ns:    ld      a,c
        or      a
        ret     z
        ld      a,(caps_on)
        or      a
        ld      a,c
        jr      z,.put
        cp      'a'
        jr      c,.up
        cp      'z' + 1
        jr      nc,.put
        sub     20h
        jr      .put
.up:    cp      'A'
        jr      c,.put
        cp      'Z' + 1
        jr      nc,.put
        add     a,20h
.put:   jp      put_char

; ---------------------------------------------------------------------------
;  音: HL = 周期。13 フレームかけて小さくなる
beep:
        ld      a,0
        ld      e,l
        call    wrpsg
        ld      a,1
        ld      e,h
        call    wrpsg
        ld      a,13
        ld      (snd_vol),a
        ld      e,a
        ld      a,8
        jp      wrpsg

sound_tick:
        ld      a,(snd_vol)
        or      a
        ret     z
        dec     a
        ld      (snd_vol),a
        ld      e,a
        ld      a,8
        jp      wrpsg

; ---------------------------------------------------------------------------
;  速さ (%) と棒グラフ
update_speed:
        ld      hl,(spin_cnt)
        ld      de,SPD_LIMIT
        or      a
        sbc     hl,de
        ret     nc
        ld      hl,(spin_cnt)
        ld      de,(spd_base)
        or      a
        sbc     hl,de
        jr      c,.ok
        ld      hl,(spin_cnt)
        ld      (spd_base),hl
.ok:    ld      de,(spin_cnt)
        ld      a,100
        call    mul8x16
        ld      a,c
        ld      de,(spd_base)
        call    div24
        ld      a,l             ; 0-100
        ld      (spd_pct),a
        call    fmt_num
        ld      hl,numbuf       ; 先頭の 0 は空白に
        ld      a,(hl)
        cp      '0'
        jr      nz,.p
        ld      (hl),' '
        inc     hl
        ld      a,(hl)
        cp      '0'
        jr      nz,.p
        ld      (hl),' '
.p:     ld      bc,108 << 8 | PANEL_Y1
        ld      a,PWHITE
        call    at_color
        ld      hl,numbuf
        call    draw_str
        ; 棒 (BAR_W ドット)
        ld      a,(spd_pct)
        ld      e,a
        ld      d,0
        ld      a,BAR_W
        call    mul8x16
        ld      a,c
        ld      de,100
        call    div24
        ld      a,l
        ld      (bar_px),a
        or      a
        jr      z,.rest
        ld      (rc_w),a
        ld      a,BAR_X
        ld      (rc_x),a
        ld      a,(spd_pct)
        cp      BAR_LOW
        ld      a,C_LGREEN
        jr      nc,.col
        ld      a,C_YELLOW
.col:   call    bar_fill
.rest:  ld      a,(bar_px)
        cp      BAR_W
        ret     nc
        ld      b,a
        add     a,BAR_X
        ld      (rc_x),a
        ld      a,BAR_W
        sub     b
        ld      (rc_w),a
        ld      a,C_BLACK
bar_fill:
        ld      (rc_c),a
        ld      a,PANEL_Y1 + 2
        ld      (rc_y),a
        ld      a,4
        ld      (rc_h),a
        jp      lmmv

; ---------------------------------------------------------------------------
;  連射の表示 (1 秒ごと)
update_rates:
        ld      hl,rf_cnt
        ld      de,rf_pos
        ld      b,3
.l:     push    bc
        ld      a,(hl)
        ld      (hl),0
        inc     hl
        cp      100
        jr      c,.ok
        ld      a,99
.ok:    push    hl
        push    de
        call    fmt_num
        pop     de
        ld      a,(de)
        ld      b,a
        inc     de
        ld      a,(de)
        ld      c,a
        inc     de
        ld      a,(de)
        inc     de
        push    de
        call    at_color
        ld      hl,numbuf + 1
        call    draw_str
        pop     de
        pop     hl
        pop     bc
        djnz    .l
        ret

rf_pos:     db 64, PANEL_Y2, PWHITE         ; SPACE
            db 84, PADY + 26, WHITE         ; JOY1 A
            db 212, PADY + 26, WHITE        ; JOY2 A

; キー / パッドの確認済みの数
;  合格したら緑の地に黒字 (キーボードは 88 キー全部、パッドは JOY1 と JOY2 の両方)
draw_counts:
        xor     a
        ld      (need_counts),a
        ld      a,(cnt_kbd)
        ld      e,a
        ld      a,(pass_st)
        and     1
        ld      bc,136 << 8 | STAT1_Y
        ld      hl,s_cntkey
        call    cnt_line
        ld      a,(cnt_pad)
        ld      e,a
        ld      a,(pass_st)
        and     6
        xor     6               ; 0 = 両方合格
        sub     1
        sbc     a,a             ; 両方合格なら 0FFh
        ld      bc,196 << 8 | STAT1_Y
        ld      hl,s_cntpad
        ; fall through

; A = 合格 (0 以外), E = 数, BC = 位置, HL = "KEY:", 0, "/88", 0
cnt_line:
        push    hl
        push    bc
        push    af
        ld      a,e
        call    fmt_num
        pop     af
        pop     bc
        or      a
        ld      a,WHITE
        jr      z,.c
        ld      a,C_BLACK << 4 | C_LGREEN
.c:     call    at_color
        pop     hl
        call    draw_str
        push    hl
        ld      hl,numbuf + 1
        call    draw_str
        pop     hl
        inc     hl
        jp      draw_str

; ---------------------------------------------------------------------------
;  合格の判定 (毎フレーム)
;   キーボード: 88 キー全部 + 右 SHIFT も緑 -> "ALL KEYS OK" とファンファーレ
;   JOY1 / JOY2: それぞれ 6 つ全部 -> "JOY1 OK" と短いファンファーレ
;   全部: "ALL KEYS AND PADS OK" とファンファーレ
;  パッドを持っていない人はキーボードの合格で終わりにできる
check_pass:
        ld      a,(pass_st)
        ld      c,a
        bit     0,c
        jr      nz,.j1
        ld      a,(cnt_kbd)
        cp      KBD_TOTAL
        jr      c,.j1
        ld      a,(shift_cnt)
        cp      2
        jr      c,.j1
        set     0,c
        push    bc
        ld      hl,s_kbdok
        call    show_banner
        ld      hl,fan_long
        call    fan_start
        pop     bc
.j1:    bit     1,c
        jr      nz,.j2
        ld      hl,keystate + NKBD
        call    pad_full
        jr      nz,.j2
        set     1,c
        push    bc
        ld      bc,40 << 8 | PADY + 1
        ld      hl,s_joy1ok
        call    .ok
        pop     bc
.j2:    bit     2,c
        jr      nz,.all
        ld      hl,keystate + NKBD + 6
        call    pad_full
        jr      nz,.all
        set     2,c
        push    bc
        ld      bc,168 << 8 | PADY + 1
        ld      hl,s_joy2ok
        call    .ok
        pop     bc
.all:   ld      a,c
        cp      07h             ; bit3 がまだで、ほかは全部合格
        jr      nz,.st
        set     3,c
        push    bc
        ld      hl,s_allok
        call    show_banner
        ld      hl,fan_long
        call    fan_start
        pop     bc
.st:    ld      a,(pass_st)
        cp      c
        ret     z
        ld      a,c
        ld      (pass_st),a
        ld      a,1
        ld      (need_counts),a
        ret
.ok:    ld      a,C_BLACK << 4 | C_LGREEN
        call    at_color
        call    draw_str
        ld      hl,fan_short
        jp      fan_start

; HL = パッドの 6 項目の状態。全部確認済みなら Z
pad_full:
        ld      b,6
.l:     ld      a,(hl)
        or      a
        jr      z,.no
        inc     hl
        djnz    .l
        xor     a
        ret                     ; Z
.no:    or      1
        ret                     ; NZ

; 入力欄を緑にして真ん中にメッセージ (HL)。次に文字を打つと消える
show_banner:
        push    hl
        call    reset_text
        ld      a,C_LGREEN
        call    fill_text
        pop     hl
        push    hl
        ld      b,0
.len:   ld      a,(hl)
        or      a
        jr      z,.lend
        inc     b
        inc     hl
        jr      .len
.lend:  ld      a,b
        add     a,a
        add     a,b
        add     a,a             ; 文字数 * 6
        neg                     ; 256 - 幅
        srl     a
        inc     a
        ld      (dc_x),a
        ld      a,TEXT_Y + 8
        ld      (dc_y),a
        ld      a,C_BLACK << 4 | C_LGREEN
        ld      (dc_col),a
        pop     hl
        call    draw_str
        ld      a,1
        ld      (banner_on),a
        ret

; 帯を消して入力欄を空に戻す
clear_text:
        call    reset_text
        ld      a,C_BLACK
        ; fall through
; 入力欄を A の色で塗る
fill_text:
        ld      (rc_c),a
        xor     a
        ld      (rc_x),a
        ld      (rc_w),a                ; 0 = 256
        ld      (banner_on),a
        ld      a,TEXT_TOP
        ld      (rc_y),a
        ld      a,212 - TEXT_TOP
        ld      (rc_h),a
        jp      lmmv

reset_text:
        ld      hl,text_buf
        ld      de,text_buf + 1
        ld      bc,TEXT_COLS * TEXT_LINES - 1
        ld      (hl),' '
        ldir
        xor     a
        ld      (tx_col),a
        ld      (tx_line),a
        ret

; ---------------------------------------------------------------------------
;  合格のファンファーレ。FM 音源 (MSX-MUSIC の OPLL, ポート 7Ch / 7Dh) があればそれで、
;  なければ PSG のトーン B / C で鳴らす。1 フレームに 1 回 fan_tick を呼ぶ
;  楽譜: 長さ (フレーム, 0 = 終わり), 3 声の音 (オクターブ * 12 + 半音, 0 = 休み, HOLD = そのまま)

; MSX-MUSIC を探す: どこかのスロットの 401Ch に "OPLL" があれば使う。
; 本体内蔵 ("APRL") はそのまま使える。FM-PAC など ("PAC2" ほか) は 7FF6h の bit0 で I/O を有効にする
detect_fm:
        ld      c,0
.p:     ld      hl,EXPTBL
        ld      e,c
        ld      d,0
        add     hl,de
        ld      a,(hl)
        and     80h
        or      c
        ld      b,a             ; スロット番号 (拡張なら bit7 + 拡張スロット 0)
.s:     push    bc
        ld      a,b
        call    .chk
        pop     bc
        ret     c
        bit     7,b
        jr      z,.np
        ld      a,b
        add     a,4
        ld      b,a
        and     0Ch
        jr      nz,.s
.np:    inc     c
        ld      a,c
        cp      4
        jr      c,.p
        ret
.chk:   ld      (fm_slot),a
        ld      hl,401Ch
        ld      de,s_opll
        call    .cmp4
        jr      nz,.no
        ld      hl,4018h
        ld      de,s_aprl
        call    .cmp4
        jr      z,.ok
        ld      a,(fm_slot)
        ld      hl,7FF6h
        call    RDSLT
        or      1
        ld      e,a
        ld      a,(fm_slot)
        ld      hl,7FF6h
        call    WRSLT
.ok:    ld      a,1
        ld      (fm_on),a
        ld      a,0Eh           ; リズムを止める
        ld      e,0
        call    fm_wr
        ld      b,0
.ko:    ld      a,20h           ; 全チャンネルの音を止める
        add     a,b
        ld      e,0
        call    fm_wr
        inc     b
        ld      a,b
        cp      9
        jr      c,.ko
        ld      hl,fm_inst
        ld      b,0
.in:    ld      a,30h           ; 音色と音量
        add     a,b
        ld      e,(hl)
        call    fm_wr
        inc     hl
        inc     b
        ld      a,b
        cp      3
        jr      c,.in
        scf
        ret
.no:    or      a
        ret
; スロット (fm_slot) の HL からの 4 バイトが DE の文字列と同じなら Z
.cmp4:  ld      b,4
.cl:    push    bc
        push    de
        ld      a,(fm_slot)
        call    RDSLT
        pop     de
        pop     bc
        ex      de,hl
        cp      (hl)
        ex      de,hl
        ret     nz
        inc     hl
        inc     de
        djnz    .cl
        ret

; OPLL に書く: A = レジスタ, E = 値 (書いたあとは 84 クロック以上待つ)
fm_wr:
        out     (7Ch),a
        ld      a,e
        out     (7Dh),a
        push    bc
        ld      b,6
.w:     djnz    .w
        pop     bc
        ret

; HL = 楽譜
fan_start:
        ld      (fan_ptr),hl
        ld      a,1
        ld      (fan_tmr),a
        ret

fan_tick:
        ld      hl,(fan_ptr)
        ld      a,h
        or      l
        ret     z
        ld      a,(fan_vol)     ; PSG のときは少しずつ小さく
        cp      10
        jr      c,.nd
        dec     a
        ld      (fan_vol),a
        call    fan_psgvol
.nd:    ld      hl,fan_tmr
        dec     (hl)
        ret     nz
        ld      hl,(fan_ptr)
        ld      a,(hl)
        or      a
        jr      z,fan_stop
        ld      (fan_tmr),a
        inc     hl
        ld      b,0
.ch:    ld      a,(hl)
        push    hl
        push    bc
        call    fan_note
        pop     bc
        pop     hl
        inc     hl
        inc     b
        ld      a,b
        cp      3
        jr      c,.ch
        ld      (fan_ptr),hl
        ld      a,13
        ld      (fan_vol),a
        jr      fan_psgvol

; 鳴らし終わり / 終了時: 音を止める (FM は余韻が残るよう key off だけ)
fan_stop:
        ld      hl,0
        ld      (fan_ptr),hl
        xor     a
        ld      (fan_vol),a
        call    fan_psgvol
        ld      a,(fm_on)
        or      a
        ret     z
        ld      b,0
.l:     call    fm_keyoff
        inc     b
        ld      a,b
        cp      3
        jr      c,.l
        ret

; PSG のトーン B / C の音量 = fan_vol (FM のときは使わない)
fan_psgvol:
        ld      a,(fm_on)
        or      a
        ret     nz
        ld      a,(fan_vol)
        ld      e,a
        ld      a,9
        call    wrpsg
        ld      a,10
        jp      wrpsg

; FM チャンネル B の key off (音の高さはそのまま)
fm_keyoff:
        ld      hl,fm_hi
        ld      e,b
        ld      d,0
        add     hl,de
        ld      a,(hl)
        and     0EFh
        ld      e,a
        ld      a,20h
        add     a,b
        jp      fm_wr

HOLD        equ 0FFh

; A = 音, B = 声 (0-2)
fan_note:
        cp      HOLD
        ret     z
        ld      c,a
        ld      a,(fm_on)
        or      a
        jr      z,.psg
        call    fm_keyoff
        ld      a,c
        or      a
        ret     z               ; 休み
        call    .split          ; D = オクターブ, HL = 表の位置
        push    de
        ld      de,fm_ftab
        add     hl,de
        pop     de
        ld      a,10h           ; F-Number 下位
        add     a,b
        ld      e,(hl)
        call    fm_wr
        inc     hl
        ld      a,d             ; ブロック = オクターブ
        add     a,a
        or      (hl)            ; F-Number bit8
        or      10h             ; key on
        ld      e,a
        push    hl
        ld      hl,fm_hi
        ld      a,l
        add     a,b
        ld      l,a
        jr      nc,.h
        inc     h
.h:     ld      (hl),e
        pop     hl
        ld      a,20h
        add     a,b
        jp      fm_wr
.psg:   ld      a,b             ; PSG は上の 2 声だけ (B, C)
        cp      2
        ret     nc
        ld      a,c
        or      a
        ret     z
        call    .split
        push    de
        ld      de,psg_ptab
        add     hl,de
        pop     de
        ld      e,(hl)
        inc     hl
        ld      h,(hl)
        ld      l,e             ; オクターブ 4 の周期
.o:     ld      a,d
        cp      4
        jr      z,.set
        jr      c,.lo
        srl     h
        rr      l
        dec     d
        jr      .o
.lo:    add     hl,hl
        inc     d
        jr      .o
.set:   ld      a,b
        add     a,a
        add     a,2             ; R#2 / R#4
        ld      c,a
        ld      e,l
        call    wrpsg
        ld      a,c
        inc     a
        ld      e,h
        jp      wrpsg
; C = 音 -> D = オクターブ, HL = 半音 * 2
.split: ld      a,c
        ld      d,0
.sp:    cp      12
        jr      c,.sd
        sub     12
        inc     d
        jr      .sp
.sd:    add     a,a
        ld      l,a
        ld      h,0
        ret

; ---------------------------------------------------------------------------
;  PAUSE キー: 本体の PAUSE は CPU を止めるので、キーとしては読めない。
;  時計 IC (RP5C01) は止まらないので、前の回から 2 秒以上進んでいたら
;  「その間 CPU が止まっていた = PAUSE が効いた」とみなして緑にする
check_pause:
        call    read_rtc
        push    hl
        ld      de,(rtc_prev)
        or      a
        sbc     hl,de
        jr      nc,.pos
        ld      de,3600
        add     hl,de
.pos:   pop     de
        ld      (rtc_prev),de
        ld      a,h
        or      a
        jr      nz,.paused
        ld      a,l
        cp      2
        ret     c
.paused:
        ld      a,1
        ld      (pause_seen),a
        ld      ix,pause_key
        call    color_key
        ld      a,0FEh
        ld      (press_idx),a
        ld      l,(ix + K_PER)
        ld      h,(ix + K_PER + 1)
        call    beep
        jp      draw_last

; HL = 時計の「時」の中の秒 (0-3599)。桁上がりの途中を読まないよう 2 回同じになるまで読む
read_rtc:
        call    .read
        push    hl
        call    .read
        pop     de
        or      a
        sbc     hl,de
        add     hl,de
        jr      nz,read_rtc
        ret
.read:  ld      a,0Dh           ; モードレジスタ: ブロック 0 にする (タイマーなどのビットはそのまま)
        out     (0B4h),a
        in      a,(0B5h)
        and     0Fh
        ld      (rtc_mode),a
        and     0Ch
        out     (0B5h),a
        ld      c,1
        call    .tens           ; 秒
        ld      (rtc_sec),a
        ld      c,3
        call    .tens           ; 分
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,hl
        ld      d,h
        ld      e,l             ; *4
        add     hl,hl
        add     hl,hl
        add     hl,hl
        add     hl,hl           ; *64
        or      a
        sbc     hl,de           ; *60
        ld      a,(rtc_sec)
        ld      e,a
        ld      d,0
        add     hl,de
        ld      a,0Dh
        out     (0B4h),a
        ld      a,(rtc_mode)
        out     (0B5h),a
        ret
; A = レジスタ C (十の位) * 10 + レジスタ C-1 (一の位)
.tens:  ld      a,c
        out     (0B4h),a
        in      a,(0B5h)
        and     0Fh
        ld      b,a
        add     a,a
        add     a,a
        add     a,b
        add     a,a             ; *10
        ld      b,a
        ld      a,c
        dec     a
        out     (0B4h),a
        in      a,(0B5h)
        and     0Fh
        add     a,b
        ret

; 最後に押したキーの名前 (6 文字)
draw_last:
        ld      a,(press_idx)
        ld      hl,last_idx
        cp      (hl)
        ret     z               ; 同じキーなら描き直さない
        ld      (hl),a
        call    get_label
        ld      de,lastbuf
        ld      b,6
.l:     ld      a,(hl)
        or      a
        jr      z,.pad
        ld      (de),a
        inc     hl
        inc     de
        djnz    .l
        jr      .end
.pad:   ld      a,' '
.p2:    ld      (de),a
        inc     de
        djnz    .p2
.end:   xor     a
        ld      (de),a
        ld      bc,30 << 8 | STAT1_Y
        call    at_white
        ld      hl,lastbuf
        jp      draw_str

; CAP / かな のランプ (点灯 = 赤)
draw_leds:
        ld      a,LAMP_Y
        ld      (rc_y),a
        ld      a,9
        ld      (rc_w),a
        ld      a,3
        ld      (rc_h),a
        ld      a,164
        ld      (rc_x),a
        ld      a,(caps_on)
        call    .lamp
        ld      a,189
        ld      (rc_x),a
        ld      a,(kana_on)
.lamp:  or      a
        ld      a,C_LAMP
        jr      z,.set
        ld      a,C_RED
.set:   ld      (rc_c),a
        jp      lmmv

; ---------------------------------------------------------------------------
;  入力文字の欄
put_char:
        ld      (pc_ch),a
        ld      a,(banner_on)   ; 合格の帯が出ていたら消してから書く
        or      a
        call    nz,clear_text
        call    buf_ptr         ; カーソルを消す
        call    draw_at_cursor
        ld      a,(pc_ch)
        cp      0Dh
        jr      z,.nl
        cp      08h
        jr      z,.bs
        call    buf_ptr
        ld      a,(pc_ch)
        ld      (hl),a
        call    draw_at_cursor
        ld      a,(tx_col)
        inc     a
        ld      (tx_col),a
        cp      TEXT_COLS
        jr      c,.done
.nl:    xor     a
        ld      (tx_col),a
        ld      a,(tx_line)
        inc     a
        cp      TEXT_LINES
        jr      c,.nl2
        call    scroll_text
        ld      a,TEXT_LINES - 1
.nl2:   ld      (tx_line),a
        jr      .done
.bs:    ld      a,(tx_col)
        or      a
        jr      z,.done
        dec     a
        ld      (tx_col),a
        call    buf_ptr
        ld      (hl),' '
        call    draw_at_cursor
.done:
draw_cursor:
        call    cursor_xy
        ld      a,'_'
        jp      draw_char

; HL = text_buf の現在位置
buf_ptr:
        ld      a,(tx_line)
        ld      hl,text_buf
        ld      de,TEXT_COLS
        or      a
        jr      z,.c
        ld      b,a
.l:     add     hl,de
        djnz    .l
.c:     ld      a,(tx_col)
        ld      e,a
        add     hl,de
        ret

; カーソルの位置と色 (白 / 黒)
cursor_xy:
        ld      a,C_WHITE << 4 | C_BLACK
        ld      (dc_col),a
        ld      a,(tx_col)
        ld      b,a
        add     a,a
        add     a,b
        add     a,a             ; *6
        add     a,TEXT_X
        ld      (dc_x),a
        ld      a,(tx_line)
        add     a,a
        add     a,a
        add     a,a
        add     a,TEXT_Y
        ld      (dc_y),a
        ret

draw_at_cursor:
        push    hl
        call    cursor_xy
        pop     hl
        ld      a,(hl)
        jp      draw_char

; 1 行上へ (VDP の HMMM で写して、最後の行を消す)
scroll_text:
        ld      hl,text_buf + TEXT_COLS
        ld      de,text_buf
        ld      bc,TEXT_COLS * (TEXT_LINES - 1)
        ldir
        ld      h,d
        ld      l,e
        inc     de
        ld      (hl),' '
        ld      bc,TEXT_COLS - 1
        ldir
        call    vdp_wait
        ld      a,32
        call    vdp_regs
        ld      hl,hmmm_scroll
        ld      b,15
        otir
        call    vdp_wait
        xor     a
        ld      (rc_x),a
        ld      a,TEXT_Y + (TEXT_LINES - 1) * 8
        ld      (rc_y),a
        xor     a
        ld      (rc_w),a          ; 0 = 256
        ld      a,8
        ld      (rc_h),a
        ld      a,C_BLACK
        ld      (rc_c),a
        jp      lmmv

hmmm_scroll:
        dw 0, TEXT_Y + 8                ; SX, SY
        dw 0, TEXT_Y                    ; DX, DY
        dw 256, (TEXT_LINES - 1) * 8    ; NX, NY
        db 0, 0, 0D0h                   ; CLR, ARG, HMMM

; ---------------------------------------------------------------------------
;  画面の固定部分
draw_static:
        ; 全体を消す
        xor     a
        ld      (rc_x),a
        ld      (rc_y),a
        ld      (rc_w),a
        ld      a,212
        ld      (rc_h),a
        ld      a,C_SCREEN
        ld      (rc_c),a
        call    lmmv
        ; 入力欄 (黒)
        ld      a,C_BLACK
        call    fill_text

        ; 上のパネル・ランプ・棒の枠
        ld      hl,st_rects
        ld      b,ST_RECTS
.rc:    push    bc
        ld      de,rc_x
        ld      bc,5
        ldir
        push    hl
        call    lmmv
        pop     hl
        pop     bc
        djnz    .rc
        ; 左下の赤い点 (飾り)
        ld      a,1
        ld      (rc_w),a
        ld      (rc_h),a
        ld      a,C_RED
        ld      (rc_c),a
        ld      b,6
        ld      c,R5 + 2
.dy:    ld      a,c
        ld      (rc_y),a
        ld      e,1
.dx:    ld      a,e
        ld      (rc_x),a
        push    bc
        call    lmmv
        pop     bc
        inc     e
        inc     e
        ld      a,e
        cp      11
        jr      c,.dx
        inc     c
        inc     c
        djnz    .dy

        ld      hl,st_texts
.t:     ld      a,(hl)
        cp      0FFh
        jr      z,.keys
        ld      (dc_x),a
        inc     hl
        ld      a,(hl)
        ld      (dc_y),a
        inc     hl
        ld      a,(hl)
        ld      (dc_col),a
        inc     hl
        call    draw_str
        inc     hl
        jr      .t

.keys:  ld      ix,keytab
        ld      b,NKEYS
.k:     push    bc
        call    draw_key
        ld      de,ENTSZ
        add     ix,de
        pop     bc
        djnz    .k
        ld      ix,pause_key
        call    draw_key
        call    draw_leds
        call    draw_cursor
        ld      a,100
        ld      (spd_pct),a
        ld      a,BAR_X
        ld      (rc_x),a
        ld      a,BAR_W
        ld      (rc_w),a
        ld      a,C_LGREEN
        jp      bar_fill

; 1 つのキーを描く (黒い枠・角を丸く・中身)
draw_key:
        bit     3,(ix + K_FLG)
        jp      nz,draw_pill
        ld      a,(ix + K_X)
        ld      (rc_x),a
        ld      a,(ix + K_Y)
        ld      (rc_y),a
        ld      a,(ix + K_W)
        ld      (rc_w),a
        ld      a,(ix + K_H)
        ld      (rc_h),a
        ld      a,C_BLACK
        ld      (rc_c),a
        call    lmmv
        ld      a,1
        ld      (rc_w),a
        ld      (rc_h),a
        ld      a,C_SCREEN
        ld      (rc_c),a
        call    lmmv                    ; 左上
        ld      a,(ix + K_X)
        add     a,(ix + K_W)
        dec     a
        ld      (rc_x),a
        call    lmmv                    ; 右上
        ld      a,(ix + K_Y)
        add     a,(ix + K_H)
        dec     a
        ld      (rc_y),a
        call    lmmv                    ; 右下
        ld      a,(ix + K_X)
        ld      (rc_x),a
        call    lmmv                    ; 左下
        xor     a
        ; fall through

; キーの中身と名前: A = 状態 (0 = 未確認 / 1 = 確認済み / 2 = 押されている)
color_key:
        ld      hl,state_colors
        or      a
        jr      nz,.st
        bit     4,(ix + K_FLG)
        jr      z,.ny
        ld      a,4             ; 黄色
        jr      .st
.ny:    bit     2,(ix + K_FLG)
        jr      z,.st           ; A = 0: 黒いキー
        ld      a,3             ; 灰色の文字キー
.st:    ld      e,a
        ld      d,0
        add     hl,de
        ld      a,(hl)
        ld      (dc_col),a
        and     0Fh
        ld      (rc_c),a
        bit     3,(ix + K_FLG)
        jp      nz,fill_pill
        ld      a,(ix + K_X)
        inc     a
        ld      (rc_x),a
        ld      a,(ix + K_Y)
        inc     a
        ld      (rc_y),a
        ld      a,(ix + K_W)
        sub     2
        ld      (rc_w),a
        ld      a,(ix + K_H)
        sub     2
        ld      (rc_h),a
        call    lmmv
        ld      a,(ix + K_H)
        sub     7
        srl     a
        add     a,(ix + K_Y)
        ; fall through

; 名前をキーの幅の真ん中に書く: A = y, 色は (dc_col)
key_label:
        ld      (dc_y),a
        call    get_label
        push    hl
        ld      b,0
.len:   ld      a,(hl)
        or      a
        jr      z,.lend
        inc     b
        inc     hl
        jr      .len
.lend:  ld      a,b
        add     a,a
        add     a,b
        add     a,a             ; len * 6
        ld      c,a
        ld      a,(ix + K_W)
        sub     c
        cp      3
        jr      c,.x            ; 余りが 2 ドット以下ならそのまま (右の枠を消さない)
        srl     a
        inc     a               ; 字の右 1 ドットは空きなので 1 ドット右へ
        jr      .ad
.x:     srl     a
.ad:    add     a,(ix + K_X)
        ld      (dc_x),a
        pop     hl
        jp      draw_str

; F キーの段: 名前の下に細長いボタン (黒い枠)
draw_pill:
        ld      a,C_WHITE << 4 | C_SCREEN
        ld      (dc_col),a
        ld      a,(ix + K_Y)
        call    key_label
        ld      a,C_BLACK
        ld      (rc_c),a
        ld      a,(ix + K_X)
        ld      (rc_x),a
        ld      a,(ix + K_W)
        ld      (rc_w),a
        ld      a,(ix + K_Y)
        add     a,9
        ld      (rc_y),a
        ld      a,5
        ld      (rc_h),a
        call    lmmv
        ld      hl,rc_x
        inc     (hl)
        ld      hl,rc_w
        dec     (hl)
        dec     (hl)
        ld      hl,rc_y
        dec     (hl)
        ld      a,7
        ld      (rc_h),a
        call    lmmv
        xor     a
        jp      color_key

; ボタンの中身を (rc_c) で塗る
fill_pill:
        ld      a,(ix + K_X)
        add     a,2
        ld      (rc_x),a
        ld      a,(ix + K_W)
        sub     4
        ld      (rc_w),a
        ld      a,(ix + K_Y)
        add     a,9
        ld      (rc_y),a
        ld      a,5
        ld      (rc_h),a
        call    lmmv
        ld      hl,rc_x
        dec     (hl)
        ld      hl,rc_w
        inc     (hl)
        inc     (hl)
        ld      hl,rc_y
        inc     (hl)
        ld      a,3
        ld      (rc_h),a
        jp      lmmv

state_colors:
        db C_WHITE << 4 | C_KEYBG       ; 未確認 (黒いキー)
        db C_BLACK << 4 | C_LGREEN      ; 確認済み
        db C_WHITE << 4 | C_RED         ; 押されている
        db C_WHITE << 4 | C_LETTER      ; 未確認 (灰色の文字キー)
        db C_BLACK << 4 | C_YELLOW      ; 未確認 (PAUSE)

; HL = 項目 IX の表示名 (0 終わり)
get_label:
        ld      l,(ix + K_LBL)
        ld      h,(ix + K_LBL + 1)
        ld      a,h
        or      a
        ret     nz
        ld      a,l
        ld      (lblbuf),a
        xor     a
        ld      (lblbuf + 1),a
        ld      hl,lblbuf
        ret

; 文字の位置 B = x, C = y と色 (白 / 青)
at_white:
        ld      a,C_WHITE << 4 | C_SCREEN
at_color:
        ld      (dc_col),a
        ld      a,b
        ld      (dc_x),a
        ld      a,c
        ld      (dc_y),a
        ret

; ---------------------------------------------------------------------------
;  VDP / PSG
wrvdp:  ; B = 値, C = レジスタ
        ld      a,b
        out     (99h),a
        ld      a,c
        or      80h
        out     (99h),a
        ret

wrpsg:  ; A = レジスタ, E = 値
        out     (0A0h),a
        ld      a,e
        out     (0A1h),a
        ret

; パレット 16 色を書く: HL = 表 (R << 4 | B, G の順)
set_pal:
        xor     a
        out     (99h),a
        ld      a,80h + 16
        out     (99h),a
        ld      bc,32 << 8 | 9Ah
        otir
        ret

; VDP コマンドの終わりを待つ (S#2 の CE)。終わったら R#15 = 0 に戻す
vdp_wait:
        ld      a,2
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
.w:     in      a,(99h)
        rrca
        jr      c,.w
        xor     a
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ret

; R#17 = A (自動で番号が増える)。C = 9Bh
vdp_regs:
        out     (99h),a
        ld      a,80h + 17
        out     (99h),a
        ld      c,9Bh
        ret

; 四角を塗る (LMMV): (rc_x), (rc_y), (rc_w: 0 = 256), (rc_h), (rc_c)
lmmv:
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        ld      a,(rc_x)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(rc_y)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(rc_w)
        out     (c),a
        or      a
        ld      a,0
        jr      nz,.w
        inc     a
.w:     out     (c),a
        ld      a,(rc_h)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(rc_c)
        out     (c),a
        xor     a
        out     (c),a           ; ARG
        ld      a,80h           ; LMMV
        out     (c),a
        ret

; ---------------------------------------------------------------------------
;  文字 (6x8, 背景つき)。A = 文字, (dc_x), (dc_y), (dc_col) = 前景 << 4 | 背景
;  0-7 は自前の文字 (矢印)、それ以外は BIOS のフォント。VDP の LMMC で送る
draw_char:
        push    hl
        push    bc
        push    de
        push    af
        call    sample_rapid    ; 描画が長引いても連射を数え落とさないように
        pop     af
        ld      l,a
        ld      h,0
        add     hl,hl
        add     hl,hl
        add     hl,hl
        cp      8
        ld      de,cust_glyph
        jr      c,.got
        ld      de,(CGTABL)
.got:   add     hl,de
        ld      a,(dc_col)
        ld      e,a
        and     0Fh
        ld      d,a             ; D = 背景
        ld      a,e
        rrca
        rrca
        rrca
        rrca
        and     0Fh
        ld      e,a             ; E = 前景
        ld      a,(hl)
        ld      (dc_bits),a
        call    vdp_wait
        ld      a,36
        call    vdp_regs
        ld      a,(dc_x)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(dc_y)
        out     (c),a
        xor     a
        out     (c),a
        ld      a,6
        out     (c),a
        xor     a
        out     (c),a
        ld      a,8
        out     (c),a
        xor     a
        out     (c),a
        ld      a,(dc_bits)     ; 最初の 1 ドットは CLR で渡す
        rlca
        ld      a,d
        jr      nc,.c0
        ld      a,e
.c0:    out     (c),a
        xor     a
        out     (c),a           ; ARG
        ld      a,0B0h          ; LMMC
        out     (c),a
        ld      a,2             ; S#2 を見ながら残りを送る
        out     (99h),a
        ld      a,8Fh
        out     (99h),a
        ld      a,44 + 80h      ; R#44 に書き続ける (番号を増やさない)
        out     (99h),a
        ld      a,80h + 17
        out     (99h),a
        ld      b,5             ; 1 行目の残り 5 ドット
        ld      a,(dc_bits)
        add     a,a
        jr      .row
.next:  inc     hl
        ld      a,(hl)
        ld      b,6
.row:   ld      (dc_bits),a
.px:    in      a,(99h)         ; TR (bit7) を待つ
        rlca
        jr      nc,.px
        ld      a,(dc_bits)
        add     a,a
        ld      (dc_bits),a
        ld      a,d
        jr      nc,.c1
        ld      a,e
.c1:    out     (c),a
        djnz    .px
        ld      a,(dc_rows)
        inc     a
        ld      (dc_rows),a
        cp      8
        jr      c,.next
        xor     a
        ld      (dc_rows),a
        out     (99h),a         ; R#15 = 0
        ld      a,8Fh
        out     (99h),a
        pop     de
        pop     bc
        pop     hl
        ret

; HL = 文字列 (0 終わり)。終わると HL は 0 を指す
draw_str:
        ld      a,(hl)
        or      a
        ret     z
        call    draw_char
        inc     hl
        ld      a,(dc_x)
        add     a,6
        ld      (dc_x),a
        jr      draw_str

; ---------------------------------------------------------------------------
;  計算
; C:HL = DE * A
mul8x16:
        ld      hl,0
        ld      c,0
        ld      b,8
.l:     add     hl,hl
        rl      c
        add     a,a
        jr      nc,.s
        add     hl,de
        jr      nc,.s
        inc     c
.s:     djnz    .l
        ret

; A:HL / DE -> A:HL (商), BC = 余り
div24:
        ld      (dv_hi),a
        ld      bc,0
        ld      a,24
        ld      (dv_n),a
.l:     add     hl,hl
        ld      a,(dv_hi)
        rla
        ld      (dv_hi),a
        rl      c
        rl      b
        push    hl
        ld      h,b
        ld      l,c
        or      a
        sbc     hl,de
        jr      c,.no
        ld      b,h
        ld      c,l
        pop     hl
        inc     l
        jr      .nx
.no:    pop     hl
.nx:    ld      a,(dv_n)
        dec     a
        ld      (dv_n),a
        jr      nz,.l
        ld      a,(dv_hi)
        ret

; A (0-255) -> numbuf に 3 桁 + 0
fmt_num:
        ld      hl,numbuf
        ld      c,100
        call    .d
        ld      c,10
        call    .d
        add     a,'0'
        ld      (hl),a
        inc     hl
        ld      (hl),0
        ret
.d:     ld      b,'0' - 1
.d1:    inc     b
        sub     c
        jr      nc,.d1
        add     a,c
        ld      (hl),b
        inc     hl
        ret

; ###########################################################################
;  データ
cust_glyph:
        db 0, 0, 0, 0, 0, 0, 0, 0
        db 020h, 070h, 0A8h, 020h, 020h, 020h, 020h, 000h   ; 1 = 上
        db 020h, 020h, 020h, 020h, 0A8h, 070h, 020h, 000h   ; 2 = 下
        db 000h, 020h, 040h, 0F8h, 040h, 020h, 000h, 000h   ; 3 = 左
        db 000h, 020h, 010h, 0F8h, 010h, 020h, 000h, 000h   ; 4 = 右

; パレット: 本体風 (色番号の名前は上の C_xxx) と MSX2 の標準の色
        macro PAL p_r, p_g, p_b
        db p_r << 4 | p_b, p_g
        endm
xv_pal:
        PAL 0,0,0
        PAL 0,0,0
        PAL 1,6,1
        PAL 3,7,3
        PAL 2,2,2
        PAL 2,3,7
        PAL 4,2,1
        PAL 2,6,7
        PAL 7,1,1
        PAL 1,1,1
        PAL 7,6,0
        PAL 3,3,3
        PAL 4,4,4
        PAL 6,2,5
        PAL 5,5,5
        PAL 7,7,7
std_pal:
        PAL 0,0,0
        PAL 0,0,0
        PAL 1,6,1
        PAL 3,7,3
        PAL 1,1,7
        PAL 2,3,7
        PAL 5,1,1
        PAL 2,6,7
        PAL 7,1,1
        PAL 7,3,3
        PAL 6,6,1
        PAL 6,6,4
        PAL 1,4,1
        PAL 6,2,5
        PAL 5,5,5
        PAL 7,7,7

WHITE       equ C_WHITE << 4 | C_SCREEN
PWHITE      equ C_WHITE << 4 | C_KEYBG      ; 上のパネルの白い文字

; x, y, 幅 (0 = 256), 高さ, 色  (rc_x からの 5 バイトと同じ順)
st_rects:
        db 0, PANEL_Y, 0, PANEL_H, C_KEYBG
        db 0, PANEL_Y, 0, 1, C_LINE
        db 0, PANEL_Y + PANEL_H - 1, 0, 1, C_BLACK
        db BAR_X - 1, PANEL_Y1 + 1, BAR_W + 2, 6, C_BLACK
        db 163, LAMP_Y - 1, 11, 5, C_BLACK      ; CAP
        db 188, LAMP_Y - 1, 11, 5, C_BLACK      ; かな
        db 223, LAMP_Y - 1, 11, 5, C_BLACK      ; POWER (飾り。いつも点灯)
        db 224, LAMP_Y, 9, 3, C_LGREEN
ST_RECTS    equ ($ - st_rects) / 5

; x, y, 色, 文字列 ... 0FFh で終わり
st_texts:
        db 2, 1, C_WHITE << 4 | C_SCREEN, "HB-F1XV KEY", 0C1h, 0AAh, 0AFh, 0B6h, 0B0h, 0   ; チェッカー
        db 104, 1, C_GRAY << 4 | C_SCREEN, "v1.1", 0
        db 160, 1, C_CYAN << 4 | C_SCREEN, "CTRL+STOP:", 0BCh, 0ADh, 0B3h, 0D8h, 0AEh, 0B3h, 0 ; シュウリョウ
        db 40, PADY + 1, WHITE, "JOY1", 0
        db 168, PADY + 1, WHITE, "JOY2", 0
        db 48, PADY + 26, WHITE, "A", 0DAh, 0DDh, 0BCh, 0ACh, ":00/s", 0    ; Aレンシャ
        db 176, PADY + 26, WHITE, "A", 0DAh, 0DDh, 0BCh, 0ACh, ":00/s", 0
        db 4, PANEL_Y1, PWHITE, "SPEED", 0
        db 108, PANEL_Y1, PWHITE, "100%", 0
        db 4, PANEL_Y2, PWHITE, "SPACE", 0DAh, 0DDh, 0BCh, 0ACh, ":00/s", 0    ; レンシャ
        db 160, PANEL_Y1, PWHITE, "CAP", 0
        db 188, PANEL_Y1, PWHITE, 0B6h, 0C5h, 0         ; カナ
        db 214, PANEL_Y1, PWHITE, "POWER", 0
        db 0, STAT1_Y, WHITE, "LAST:", 0
        db 0FFh

; 項目: X, 幅, Y, 高さ, 行, ビット, 文字, SHIFT 文字, 周期, 表示名, フラグ
        macro KEYF p_x, p_w, p_y, p_h, p_src, p_mask, p_cn, p_cs, p_lbl, p_flg
        db p_x, p_w, p_y, p_h, p_src, p_mask, p_cn, p_cs
        dw 420 - (p_x) + (((p_y) - R0) / 15) * 12
        dw p_lbl
        db p_flg
        endm
        macro KEY p_x, p_w, p_y, p_src, p_mask, p_cn, p_cs, p_lbl          ; 黒いキー
        KEYF p_x, p_w, p_y, KEY_H, p_src, p_mask, p_cn, p_cs, p_lbl, 0
        endm
        macro KEYL p_x, p_y, p_src, p_mask, p_cn, p_cs, p_lbl               ; 灰色の文字キー
        KEYF p_x, 12, p_y, KEY_H, p_src, p_mask, p_cn, p_cs, p_lbl, 4
        endm
        macro PILL p_x, p_w, p_src, p_mask, p_lbl                           ; 名前の下に細長いボタン
        KEYF p_x, p_w, R0, PILL_H, p_src, p_mask, 0, 0, p_lbl, 8
        endm
        macro KEYX p_x, p_w, p_y, p_h, p_src, p_mask, p_per, p_lbl, p_flg
        db p_x, p_w, p_y, p_h, p_src, p_mask, 0, 0
        dw p_per
        dw p_lbl
        db p_flg
        endm
        macro PAD p_base, p_src, p_per
        KEYX p_base + 16, 16, PADY, 11, p_src, 01h, p_per, 1, 0
        KEYX p_base + 0, 16, PADY + 12, 11, p_src, 04h, p_per + 40, 3, 0
        KEYX p_base + 32, 16, PADY + 12, 11, p_src, 08h, p_per - 20, 4, 0
        KEYX p_base + 16, 16, PADY + 24, 11, p_src, 02h, p_per + 70, 2, 0
        KEYX p_base + 56, 16, PADY + 12, 11, p_src, 20h, p_per - 120, 'B', 0  ; 当時のパッドは右が A
        KEYX p_base + 80, 16, PADY + 12, 11, p_src, 10h, p_per - 100, 'A', 0
        endm

;  HB-F1XV の配置 (1 キー = 12 ドット)
;   F1 F2 F3 F4 F5 HOME INS DEL STOP PAUSE  7 8 9 /
;   ESC 1 2 3 4 5 6 7 8 9 0 - ^ ¥ BS        4 5 6 *
;   TAB  Q W E R T Y U I O P @ [  RET       1 2 3 -
;   CTRL  A S D F G H J K L ; : ] RET       0 . , +
;   SHIFT  Z X C V B N M , . / _ SHIFT         ↑
;      CAP GRAPH   SPACE   ｶﾅ SELECT         ← ↓ →
keytab:
        ; ファンクションキーの段
        PILL 0, 14, 6, 20h, s_f1
        PILL 15, 14, 6, 40h, s_f2
        PILL 30, 14, 6, 80h, s_f3
        PILL 45, 14, 7, 01h, s_f4
        PILL 60, 14, 7, 02h, s_f5
        PILL 76, 25, 8, 02h, s_home
        PILL 102, 19, 8, 04h, s_ins
        PILL 124, 19, 8, 08h, s_del
        PILL 146, 25, 7, 10h, s_stop
        ; 数字の段
        KEY 0, 24, R1, 7, 04h, 0, 0, s_esc
        KEYL 24, R1, 0, 02h, 31h, 21h, 31h   ; 1 !
        KEYL 36, R1, 0, 04h, 32h, 22h, 32h   ; 2 "
        KEYL 48, R1, 0, 08h, 33h, 23h, 33h   ; 3 #
        KEYL 60, R1, 0, 10h, 34h, 24h, 34h   ; 4 $
        KEYL 72, R1, 0, 20h, 35h, 25h, 35h   ; 5 %
        KEYL 84, R1, 0, 40h, 36h, 26h, 36h   ; 6 &
        KEYL 96, R1, 0, 80h, 37h, 27h, 37h   ; 7 '
        KEYL 108, R1, 1, 01h, 38h, 28h, 38h  ; 8 (
        KEYL 120, R1, 1, 02h, 39h, 29h, 39h  ; 9 )
        KEYL 132, R1, 0, 01h, 30h, 0, 30h    ; 0
        KEYL 144, R1, 1, 04h, 2Dh, 3Dh, 2Dh  ; - =
        KEYL 156, R1, 1, 08h, 5Eh, 7Eh, 5Eh  ; ^ ~
        KEYL 168, R1, 1, 10h, 5Ch, 7Ch, 5Ch  ; ￥ |
        KEY 180, 24, R1, 7, 20h, 08h, 08h, s_bs
        ; Q の段
        KEY 0, 30, R2, 7, 08h, 0, 0, s_tab
        KEYL 30, R2, 4, 40h, 'q', 'Q', 'Q'
        KEYL 42, R2, 5, 10h, 'w', 'W', 'W'
        KEYL 54, R2, 3, 04h, 'e', 'E', 'E'
        KEYL 66, R2, 4, 80h, 'r', 'R', 'R'
        KEYL 78, R2, 5, 02h, 't', 'T', 'T'
        KEYL 90, R2, 5, 40h, 'y', 'Y', 'Y'
        KEYL 102, R2, 5, 04h, 'u', 'U', 'U'
        KEYL 114, R2, 3, 40h, 'i', 'I', 'I'
        KEYL 126, R2, 4, 10h, 'o', 'O', 'O'
        KEYL 138, R2, 4, 20h, 'p', 'P', 'P'
        KEYL 150, R2, 1, 20h, 40h, 60h, 40h  ; @ `
        KEYL 162, R2, 1, 40h, 5Bh, 7Bh, 5Bh  ; [ {
        db 178, 26, R2, 29, 7, 80h, 0Dh, 0Dh    ; RETURN (2 段分の高さ)
        dw 250, s_ret
        db 0
        ; A の段
        KEY 0, 33, R3, 6, 02h, 0, 0, s_ctrl
        KEYL 33, R3, 2, 40h, 'a', 'A', 'A'
        KEYL 45, R3, 5, 01h, 's', 'S', 'S'
        KEYL 57, R3, 3, 02h, 'd', 'D', 'D'
        KEYL 69, R3, 3, 08h, 'f', 'F', 'F'
        KEYL 81, R3, 3, 10h, 'g', 'G', 'G'
        KEYL 93, R3, 3, 20h, 'h', 'H', 'H'
        KEYL 105, R3, 3, 80h, 'j', 'J', 'J'
        KEYL 117, R3, 4, 01h, 'k', 'K', 'K'
        KEYL 129, R3, 4, 02h, 'l', 'L', 'L'
        KEYL 141, R3, 1, 80h, 3Bh, 2Bh, 3Bh  ; ; +
        KEYL 153, R3, 2, 01h, 3Ah, 2Ah, 3Ah  ; : *
        KEYL 165, R3, 2, 02h, 5Dh, 7Dh, 5Dh  ; ] }
        ; Z の段
        KEY 0, 39, R4, 6, 01h, 0, 0, s_shift
        KEYL 39, R4, 5, 80h, 'z', 'Z', 'Z'
        KEYL 51, R4, 5, 20h, 'x', 'X', 'X'
        KEYL 63, R4, 3, 01h, 'c', 'C', 'C'
        KEYL 75, R4, 5, 08h, 'v', 'V', 'V'
        KEYL 87, R4, 2, 80h, 'b', 'B', 'B'
        KEYL 99, R4, 4, 08h, 'n', 'N', 'N'
        KEYL 111, R4, 4, 04h, 'm', 'M', 'M'
        KEYL 123, R4, 2, 04h, 2Ch, 3Ch, 2Ch  ; , <
        KEYL 135, R4, 2, 08h, 2Eh, 3Eh, 2Eh  ; . >
        KEYL 147, R4, 2, 10h, 2Fh, 3Fh, 2Fh  ; / ?
        KEYL 159, R4, 2, 20h, 5Fh, 5Fh, 5Fh  ; _
        KEYX 171, 33, R4, KEY_H, 6, 01h, 300, s_shift, 1    ; 右 SHIFT (左と同じキー)
        ; スペースの段
        KEY 15, 20, R5, 6, 08h, 0, 0, s_cap
        KEY 35, 32, R5, 6, 04h, 0, 0, s_graph
        KEY 67, 73, R5, 8, 01h, 20h, 20h, s_space
        KEY 140, 14, R5, 6, 10h, 0, 0, s_kana
        KEY 154, 38, R5, 7, 40h, 0, 0, s_select
        ; テンキー
        KEY 208, 12, T1, 10, 04h, 37h, 37h, 37h ; 7
        KEY 220, 12, T1, 10, 08h, 38h, 38h, 38h ; 8
        KEY 232, 12, T1, 10, 10h, 39h, 39h, 39h ; 9
        KEY 244, 12, T1, 9, 04h, 2Fh, 2Fh, 2Fh  ; /
        KEY 208, 12, T2, 9, 80h, 34h, 34h, 34h  ; 4
        KEY 220, 12, T2, 10, 01h, 35h, 35h, 35h ; 5
        KEY 232, 12, T2, 10, 02h, 36h, 36h, 36h ; 6
        KEY 244, 12, T2, 9, 01h, 2Ah, 2Ah, 2Ah  ; *
        KEY 208, 12, T3, 9, 10h, 31h, 31h, 31h  ; 1
        KEY 220, 12, T3, 9, 20h, 32h, 32h, 32h  ; 2
        KEY 232, 12, T3, 9, 40h, 33h, 33h, 33h  ; 3
        KEY 244, 12, T3, 10, 20h, 2Dh, 2Dh, 2Dh ; -
        KEY 208, 12, T4, 9, 08h, 30h, 30h, 30h  ; 0
        KEY 220, 12, T4, 10, 80h, 2Eh, 2Eh, 2Eh ; .
        KEY 232, 12, T4, 10, 40h, 2Ch, 2Ch, 2Ch ; ,
        KEY 244, 12, T4, 9, 02h, 2Bh, 2Bh, 2Bh  ; +
        ; カーソルキー
        KEYX 222, 20, CUR_Y, 13, 8, 20h, 256, 1, 0       ; 上
        KEYX 208, 14, CUR_Y, 26, 8, 10h, 284, 3, 0       ; 左
        KEYX 222, 20, CUR_Y + 13, 13, 8, 40h, 268, 2, 0  ; 下
        KEYX 242, 14, CUR_Y, 26, 8, 80h, 252, 4, 0       ; 右
        ; ジョイパッド
        PAD 0, 11, 220
        PAD 128, 12, 200
keytab_end:

; PAUSE キー (keytab の外。時計で判定する)
pause_key:
        db 173, 31, R0, PILL_H, 0, 0, 0, 0
        dw 150, s_pause
        db 8 + 16

        assert (keytab_end - keytab) == NKEYS * ENTSZ

s_f1:       db "F1", 0
s_f2:       db "F2", 0
s_f3:       db "F3", 0
s_f4:       db "F4", 0
s_f5:       db "F5", 0
s_select:   db "SELECT", 0
s_stop:     db "STOP", 0
s_home:     db "HOME", 0
s_ins:      db "INS", 0
s_del:      db "DEL", 0
s_esc:      db "ESC", 0
s_bs:       db "BS", 0
s_tab:      db "TAB", 0
s_ret:      db "RET", 0
s_ctrl:     db "CTRL", 0
s_shift:    db "SHIFT", 0
s_cap:      db "CAP", 0
s_graph:    db "GRAPH", 0
s_space:    db "SPACE", 0
s_kana:     db 0B6h, 0C5h, 0        ; カナ
s_pause:    db "PAUSE", 0
s_cntkey:   db "KEY:", 0, "/88", 0
s_cntpad:   db "PAD:", 0, "/12", 0
s_kbdok:    db "ALL KEYS OK", 0
s_allok:    db "ALL KEYS AND PADS OK", 0
s_joy1ok:   db "JOY1 OK", 0
s_joy2ok:   db "JOY2 OK", 0
s_opll:     db "OPLL"
s_aprl:     db "APRL"

; FM の音色 << 4 | 音量 (0 が最大): 1 声 = トランペット, 2 声 = ホルン, 3 声 = シンセベース
fm_inst:    db 7 << 4 | 1, 9 << 4 | 3, 13 << 4 | 2
; OPLL の F-Number (C から B。ブロック = オクターブで、ブロック 4 の C = 261.6Hz)
fm_ftab:    dw 172, 183, 194, 205, 217, 230, 244, 258, 274, 290, 307, 326
; PSG の周期 (オクターブ 4 の C から B。111861 / 周波数)
psg_ptab:   dw 428, 404, 381, 360, 339, 320, 302, 285, 269, 254, 240, 226

; 長さ, 1 声 (メロディ), 2 声 (和音), 3 声 (ベース)。音 = オクターブ * 12 + 半音 (C=0 ... B=11)
fan_long:
        db 5, 4*12+7, 4*12+4, 3*12+0
        db 5, 5*12+0, 4*12+7, HOLD
        db 5, 5*12+4, 5*12+0, HOLD
        db 10, 5*12+7, 5*12+4, HOLD
        db 5, 5*12+5, 5*12+2, 2*12+7
        db 5, 5*12+9, 5*12+5, HOLD
        db 10, 5*12+7, 4*12+11, HOLD
        db 45, 6*12+0, 5*12+4, 3*12+0
        db 0
fan_short:
        db 5, 5*12+4, 5*12+0, 3*12+0
        db 5, 5*12+7, 5*12+4, HOLD
        db 16, 6*12+0, 5*12+7, HOLD
        db 0

save_sp:    dw 0
            db 0            ; BLOAD 終端番地の解釈違い対策の詰め物
prog_end:
        outend

; ---- ここから下はファイルに含まれない作業領域 ----
var_start:
orig_mode:  ds 1
orig_aa:    ds 1
orig_r15:   ds 1
r15_base:   ds 1
r15_j1:     ds 1
r15_j2:     ds 1
caps_on:    ds 1
kana_on:    ds 1
cur_state:  ds 13
keystate:   ds NKEYS
old_st:     ds 1
press_idx:  ds 1
cnt_kbd:    ds 1
cnt_pad:    ds 1
need_counts: ds 1
exit_cnt:   ds 1
snd_vol:    ds 1
mframe:     ds 1
vfr:        ds 1
spin_cnt:   ds 2
spd_base:   ds 2
spd_pct:    ds 1
bar_px:     ds 1
rf_raw:     ds 1
rf_deb:     ds 1
rf_cnt:     ds 5
tx_col:     ds 1
tx_line:    ds 1
pc_ch:      ds 1
rc_x:         ds 1
rc_y:         ds 1
rc_w:         ds 1
rc_h:         ds 1
rc_c:         ds 1
dc_x:       ds 1
dc_y:       ds 1
dc_col:     ds 1
dc_bits:    ds 1
dc_rows:    ds 1
dv_hi:      ds 1
dv_n:       ds 1
numbuf:     ds 4
lblbuf:     ds 2
lastbuf:    ds 7
last_idx:   ds 1
shift_cnt:  ds 1
rtc_prev:   ds 2
rtc_mode:   ds 1
rtc_sec:    ds 1
pause_seen: ds 1
pass_st:    ds 1           ; 合格: bit0 キーボード / bit1 JOY1 / bit2 JOY2 / bit3 全部
banner_on:  ds 1
fm_on:      ds 1
fm_slot:    ds 1
fm_hi:      ds 3
fan_ptr:    ds 2
fan_tmr:    ds 1
fan_vol:    ds 1
var_end:
text_buf:   ds TEXT_COLS * TEXT_LINES
            assert $ < 0C000h
