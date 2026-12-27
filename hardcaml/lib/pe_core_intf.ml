module I = struct
  type 'a t =
    { clk : 'a
    ; rst_n : 'a
    ; ena : 'a
    ; ui_sync : 'a [@bits 8]
    ; uio_sync : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

module O = struct
  type 'a t =
    { uo_out : 'a [@bits 8]
    ; uio_out : 'a [@bits 8]
    ; uio_oe : 'a [@bits 8]
    }
  [@@deriving sexp_of, hardcaml]
end

module Dbg = struct
  type 'a t =
    { uo_out : 'a [@bits 8]
    ; uio_out : 'a [@bits 8]
    ; uio_oe : 'a [@bits 8]
    ; pc0 : 'a [@bits 8]
    ; pc1 : 'a [@bits 8]
    ; regs0 : 'a [@bits 64]
    ; regs1 : 'a [@bits 64]
    ; tx0_lvl : 'a [@bits 3]
    ; tx1_lvl : 'a [@bits 3]
    ; rx0_lvl : 'a [@bits 3]
    ; rx1_lvl : 'a [@bits 3]
    ; crc0 : 'a [@bits 32]
    ; crc1 : 'a [@bits 32]
    ; wd0 : 'a [@bits 17]
    ; wd1 : 'a [@bits 17]
    ; trig : 'a [@bits 4]
    ; tset0 : 'a [@bits 4]
    ; tclr0 : 'a [@bits 4]
    ; tset1 : 'a [@bits 4]
    ; tclr1 : 'a [@bits 4]
    ; ins0 : 'a [@bits 16]
    ; ins1 : 'a [@bits 16]
    ; buf_cfg : 'a [@bits 14]
    ; txb : 'a [@bits 22]
    ; rxb : 'a [@bits 22]
    }
  [@@deriving sexp_of, hardcaml]
end
