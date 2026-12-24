; Pin-to-pin cut-through sample on lane 0.
; P1 is the synchronized input. After trigger 0, copy P1 to P0 and HALT.
    cfg 2, 1
    ldi wdl, 255
    oe p0, 1
    oe p1, 0
    set p0, 0
    trigwait 0
    in p1, msb
    mov osr, isr
    out p0, lsb
    trigset 1
    halt
