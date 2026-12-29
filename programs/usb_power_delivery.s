; USB Power Delivery transmitter, 300 kbit/s at 60 MHz. P0 = CC line driver.
; Host stream: the number of header and data bytes, then those bytes. 0 stops.
; The chip adds the preamble, SOP, 4b5b coding, CRC-32, EOP, and biphase mark coding.
; Host CRC setup: CRC-32, as for Ethernet.
; Lane 1 sets trigger 0 every 100 clocks, half a bit. Lane 0 waits for it before it moves
; the pin, so every edge is exact no matter which path the code took.
;   WDH   steps left: 17 to 10 preamble, 9 to 7 Sync-1, 6 Sync-2, 5 payload, 4 to 1 CRC, 0 EOP
;   WDL   level of the line   X  waiting high nibble + 16   Y  bits to send   CNT  how many
;   ISR   payload bytes left
packet:
    ldi wdh, 0
    ldi wdl, 0
    pull
    mov acc, osr
    jz done
    mov isr, osr
    crcinit
    ldi x, 0
    ldi wdh, 17
    trigclr 0
    trigwait 0          ; get in step with lane 1
    trigclr 0
    delay 48
    set p0, 0
    oe p0, 1            ; low for 0.9 us before the first edge. The limit is 1 us
next:
    mov acc, x
    jnz high
    mov acc, wdh
    jz eop
    sub acc, 5
    jz payload
    sub wdh, 1
    shr acc, 7
    jnz crc             ; steps 4 to 1
    ldi cnt, 5
    ldi y, 0x11         ; Sync-2
    mov acc, wdh
    sub acc, 5
    jz bit
    ldi y, 0x18         ; Sync-1
    shr acc, 2
    jz bit
    ldi y, 0xAA         ; preamble: 0 first, then 1
    ldi cnt, 8
bit:
    trigwait 0
    trigclr 0
    mov acc, y
    not wdl
    mov osr, wdl
    out p0, lsb         ; every bit starts with an edge
    shl acc, 7
    trigwait 0
    trigclr 0
    jz same
    not wdl
    mov osr, wdl
    out p0, lsb         ; a 1 has another one in the middle
same:
    shr y, 1
    djnz cnt, bit
    mov acc, wdh
    add acc, 1
    jnz next
    trigwait 0          ; the edge that ends the last bit
    trigclr 0
    nop
    not wdl
    mov osr, wdl
    out p0, lsb
    mov acc, wdl
    jz low
    delay 200           ; the line must end low
low:
    set p0, 0
    delay 120
    oe p0, 0
    delay 256
    delay 256
    delay 256
    delay 256
    delay 256
    delay 256           ; 25 us between packets
    jmp packet

payload:
    mov acc, isr
    jz paid
    sub isr, 1
    pull
    mov acc, osr
    ldi cnt, 8
crcbit:
    crcstep
    shr acc, 1
    djnz cnt, crcbit
    jmp split
paid:
    sub wdh, 1
    jmp next
eop:
    ldi wdh, 255
    ldi cnt, 5
    ldi y, 0x0D
    jmp bit
done:
    halt

.org 128
tick:
    trigset 0
    delay 98
    jmp tick

crc:
    get osr, crc0
    mov acc, wdh
    sub acc, 3
    jz split
    get osr, crc1
    add acc, 1
    jz split
    get osr, crc2
    add acc, 1
    jz split
    get osr, crc3
split:
    mov x, osr          ; low nibble first
    shr x, 4
    add x, 16
    mov acc, osr
    shl acc, 4
    shr acc, 4
    add acc, 1
    jmp encode
high:
    sub acc, 15
    ldi x, 0
encode:                 ; 4b5b: exactly one of the 16 loads runs
    ldi cnt, 5
    djnz acc, n1
    ldi y, 0x1E
n1:
    djnz acc, n2
    ldi y, 0x09
n2:
    djnz acc, n3
    ldi y, 0x14
n3:
    djnz acc, n4
    ldi y, 0x15
n4:
    djnz acc, n5
    ldi y, 0x0A
n5:
    djnz acc, n6
    ldi y, 0x0B
n6:
    djnz acc, n7
    ldi y, 0x0E
n7:
    djnz acc, n8
    ldi y, 0x0F
n8:
    djnz acc, n9
    ldi y, 0x12
n9:
    djnz acc, n10
    ldi y, 0x13
n10:
    djnz acc, n11
    ldi y, 0x16
n11:
    djnz acc, n12
    ldi y, 0x17
n12:
    djnz acc, n13
    ldi y, 0x1A
n13:
    djnz acc, n14
    ldi y, 0x1B
n14:
    djnz acc, n15
    ldi y, 0x1C
n15:
    djnz acc, n16
    ldi y, 0x1D
n16:
    jmp bit
