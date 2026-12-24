; Cross-lane trigger demo. Lane 0 sets trigger 0 then HALTs.
; Lane 1 waits on trigger 0, then drives P0 high and captures a timestamp.
; Lane 0 resets to PC 0. Lane 1 resets to PC 128.
.org 0
    ldi wdl, 255
    trigset 0
    halt

.org 128
    ldi wdl, 255
    trigwait 0
    oe p0, 1
    set p0, 1
    tscap
    halt
