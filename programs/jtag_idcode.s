; JTAG IDCODE readback (IEEE 1149.1). Lane 0 is the probe, lane 1 a target TAP.
; Both lanes: P0 = TCK, P1 = TMS, P2 = TDI, P3 = TDO.
;
; Host sends the probe two bytes: IR length (1..8) and the IDCODE opcode. The
; probe resets the TAP, loads the IR, shifts 32 DR bits, pushes them low byte
; first, and halts in Run-Test/Idle.
;
; The target has a 4-bit IR: 0001 = IDCODE 0x1D2C2001 (also after reset), anything
; else = BYPASS. It drives TDO only while shifting. It is a test partner, not a
; copy of any real chip: manufacturer field 0 is not an assigned JEDEC number. Once
; a register has shifted out it sends zeros, so it cannot sit first in a chain.

.org 0
    oe p0, 1
    oe p1, 1
    oe p2, 1
    ldi wdh, 255
    ldi wdl, 0          ; phase number
    ldi cnt, 8          ; five ones reset the TAP; then Idle, Select-DR, Select-IR
    ldi x, 0xDF
    ldi y, 0xFF
clock:
    mov osr, x          ; TMS and TDI change while TCK is low
    out p1, lsb
    mov x, osr
    mov osr, y
    out p2, lsb
    mov y, osr
    delay 10
    set p0, 1
    in p3, lsb          ; the target moved TDO after the last falling edge
    delay 15
    set p0, 0
    djnz cnt, clock

    add wdl, 1
    ldi cnt, 8
    ldi x, 0
    ldi y, 0xFF
    mov acc, wdl
    jz stop
    sub acc, 1
    jz toshift
    sub acc, 1
    jz shiftir
    sub acc, 1
    jz todr
    sub acc, 1
    jz clock            ; DR bits 0 to 7
    push
    sub acc, 1
    jz clock            ; DR bits 8 to 15
    sub acc, 1
    jz clock            ; DR bits 16 to 23
    sub acc, 1
    jz lastbyte
    ldi wdl, 255        ; Update-DR, Run-Test/Idle, then stop
    ldi cnt, 2
    ldi x, 1
    jmp clock
stop:
    halt
toshift:
    ldi cnt, 2          ; Capture-IR, Shift-IR
    jmp clock
shiftir:
    pull
    mov cnt, osr
    mov acc, osr
    ldi x, 1            ; TMS high on the last IR bit only
place:
    sub acc, 1
    jz placed
    shl x, 1
    jmp place
placed:
    pull
    mov y, osr
    jmp clock
todr:
    ldi cnt, 4          ; Update-IR, Select-DR, Capture-DR, Shift-DR
    ldi x, 3
    jmp clock
lastbyte:
    ldi x, 0x80         ; leave Shift-DR on bit 31
    jmp clock

.org 128
    cfg 1, 1            ; JPIN looks at TMS
    ldi wdl, 0          ; a state gives up after 65536 clocks without TCK
    ldi wdh, 0
reset:
    ldi x, 1            ; IDCODE is selected by reset
resetwait:
    wait rise p0
    jtmo resetwait
    jpin resetwait
runidle:
    wait rise p0
    jtmo quit
    jnpin runidle
selectdr:
    wait rise p0
    jpin selectir
    mov acc, x          ; Capture-DR
    sub acc, 1
    jz capid
    ldi osr, 0          ; BYPASS captures a zero
    wait rise p0
    jpin exit1byp
bypass:
    wait fall p0
    out p3, lsb
    oe p3, 1
    wait rise p0
    in p2, lsb
    mov osr, isr
    shr osr, 7
    jnpin bypass
exit1byp:
    wait fall p0
    oe p3, 0
    wait rise p0
    jpin updatedr
pausebyp:
    wait rise p0
    jnpin pausebyp
    wait rise p0        ; Exit2-DR
    jpin updatedr
    jmp bypass
capid:
    ldi osr, 0x01
    ldi y, 0x20
    ldi isr, 0x2C
    ldi acc, 0x1D
    ldi cnt, 8
    wait rise p0
    jpin exit1dr
shiftdr:
    wait fall p0
    out p3, lsb         ; TDO changes on the falling edge
    oe p3, 1
    djnz cnt, held
    ldi cnt, 8
    mov osr, y
    mov y, isr
    mov isr, acc
    ldi acc, 0
held:
    wait rise p0
    jnpin shiftdr
exit1dr:
    wait fall p0
    oe p3, 0
    wait rise p0
    jpin updatedr
pausedr:
    wait rise p0
    jnpin pausedr
    wait rise p0        ; Exit2-DR
    jpin updatedr
    jmp shiftdr
updatedr:
    wait rise p0
    jnpin runidle
    jmp selectdr
selectir:
    wait rise p0
    jpin reset
    ldi osr, 1          ; Capture-IR loads 0001 for TDO
    ldi isr, 0x10       ; and for an IR scan shorter than four bits
    wait rise p0
    jpin exit1ir
shiftirt:
    wait fall p0
    out p3, lsb
    oe p3, 1
    wait rise p0
    in p2, lsb
    jnpin shiftirt
exit1ir:
    wait fall p0
    oe p3, 0
    wait rise p0
    jpin updateir
pauseir:
    wait rise p0
    jnpin pauseir
    wait rise p0        ; Exit2-IR
    jnpin shiftirt
updateir:
    mov x, isr
    shr x, 4
    jmp updatedr
quit:
    halt
