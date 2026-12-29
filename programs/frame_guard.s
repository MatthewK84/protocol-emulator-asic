; Frame guard: lane 0 forwards an order while lane 1 checks it, and lane 1 can stop it.
; 10 Mbps, 6 clocks per bit, bits least significant first, idle high.
;   Input = lane 0 P1 and lane 1 P0, wired together. Output = lane 0 P0.
; Order: 0xAA, 0xD5, type 0x4F, id, quantity, price low, price high, CRC-8, then bits 1 and 0.
; The last 0 is what makes an order count. Lane 0 sends it only if lane 1 says so, which
; means a guard that does not answer blocks everything.
;
; A limit is not a number here. Each limit bit is one instruction, AND for a 1 and OR for
; a 0, so the comparison ends with the field's last bit. To change a limit, the host
; rewrites those instructions. This image: quantity up to 100, price 9500 to 10500.
;
; Trigger 1 = stop now. Trigger 2 = send the end mark.
; Lane 1 reports 2 bytes per order: 0 passed, 1 type, 2 quantity, 3 price, 4 CRC; then the id.
; Host CRC setup, lane 1: width 8, poly 0x8C reflected, init 0xFF.
.org 0
listen:
    set p0, 1
    oe p0, 1
    trigclr 1
    trigclr 2
    ldi x, 32           ; pairs of bits
    ldi wdh, 0
    ldi wdl, 0
hunt:
    wait pin p1 0
    jtmo hunt
    ldi wdl, 1          ; from here on, a look at a trigger takes 3 clocks
pair:
    in p1, msb
    mov osr, isr
    out p0, lsb
    trigwait 1
    in p1, msb
    mov osr, isr
    out p0, lsb
    jntmo cut
    nop
    djnz x, pair
    in p1, msb          ; the 1 before the end mark
    mov osr, isr
    out p0, lsb
    trigwait 2
    jtmo blocked
    in p1, msb          ; the end mark
    mov osr, isr
    out p0, lsb
    delay 4
    jmp listen
cut:
    set p0, 1
skip:                   ; the rest of the order goes nowhere
    delay 11
    djnz x, skip
    delay 8
    jmp listen
blocked:                ; no answer: wait until the line has been idle for 42 bits
    set p0, 1
    ldi wdh, 1          ; WDL is still 1
settle:
    wait edge p1
    jntmo settle
    jmp listen

order:
    cfg 2, 1            ; reports never hold up the check
    ldi cnt, 15
    ldi x, 7
    ldi osr, 1          ; bit 0: the price is high enough
    ldi wdh, 0
arrive:
    wait pin p0 0
    jtmo arrive
start:
    in p0, lsb
    delay 4
    djnz cnt, start
    in p0, lsb
    mov acc, isr
    ldi y, 0xD5
    xor acc
    jnz noise
    crcinit
type:
    in p0, lsb
    crcsteppin p0
    ldi cnt, 7
    delay 2
    djnz x, type
    in p0, lsb
    crcsteppin p0
    mov acc, isr
    ldi y, 0x4F
    xor acc
    jnz badtype
ident:
    in p0, lsb
    crcsteppin p0
    delay 3
    djnz cnt, ident
    in p0, lsb
    crcsteppin p0
    mov x, isr
    ldi acc, 0          ; bit 0: the quantity is too high
    delay 2
; Quantity. Each line on ACC is one bit of the limit, lowest first.
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    delay 2
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    shl acc, 7
    jnz badquantity     ; if not, ACC is 0 again
; Price. ACC is 1 above the upper limit and OSR is 1 from the lower limit up.
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    ldi cnt, 1
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
.org 128                ; lane 1 begins here. After a reset CNT is 0 and this jumps; here CNT is 1.
    djnz cnt, order
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    and osr
    ldi cnt, 6
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    and osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    and osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    and osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    and osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    and acc
    and osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    nop
    in p0, msb
    crcsteppin p0
    mov y, isr
    or acc
    or osr
    shl acc, 7
; CRC. The price verdict uses the rest of its first bit.
    in p0, msb
    crcsteppin p0
    jnz badprice
    mov acc, osr
    shl acc, 7
    jz badprice
check:
    in p0, msb
    crcsteppin p0
    delay 3
    djnz cnt, check
    in p0, msb
    crcsteppin p0
    crcread             ; a good order leaves 0
    jnz badcrc
    trigset 2
    ldi isr, 0
    jmp report
badtype:
    ldi isr, 1
    trigset 1
    delay 96
    jmp late
badquantity:
    ldi isr, 2
    trigset 1
late:
    delay 100
    jmp later
badprice:
    ldi isr, 3
    trigset 1
later:
    delay 42
report:
    push
    mov isr, x
    push
    delay 8             ; into the end mark
    jmp order
badcrc:
    ldi isr, 4
    push
    mov isr, x
    push
noise:                  ; not an order: wait until the line has been idle for 42 bits
    ldi wdh, 1
calm:
    wait edge p0
    jntmo calm
    jmp order
