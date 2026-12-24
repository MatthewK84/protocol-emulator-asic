; Cross-lane cut-through: lane 0 raises trigger 0, lane 1 drives P0.
; Lane 0 PC 0. Lane 1 PC 128.
.org 0
    cfg 2, 1
    ldi wdl, 255
    delay 4
    trigset 0
    halt

.org 128
    cfg 2, 1
    ldi wdl, 255
    oe p0, 1
    set p0, 0
    trigwait 0
    set p0, 1
    trigset 1
    halt
