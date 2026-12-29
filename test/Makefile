# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
PROJECT_SOURCES = project.v pe_sync2.v pe_fifo.v pe_pktbuf.v pe_watchdog.v pe_alu.v pe_crc.v pe_edge_sync.v sram_bb.v pe_imem.v pe_decode.v pe_regfile.v pe_trig.v pe_latmon.v pe_lane.v host_loader.v pe_core.v

# Behavioral model of the IHP SRAM macro. SIM skips the blackbox in sram_bb.v.
SRAM_MODEL = $(PWD)/sram_model/RM_IHPSG13_1P_256x16_c2_bm_bist.v $(PWD)/sram_model/RM_IHPSG13_1P_core_behavioral_bm_bist.v
VERILOG_SOURCES += $(SRAM_MODEL)
COMPILE_ARGS += -DFUNCTIONAL -DSIM

ifneq ($(GATES),yes)

# RTL simulation:
SIM_BUILD				= sim_build/rtl
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation:
SIM_BUILD				= sim_build/gl
COMPILE_ARGS    += -DGL_TEST
COMPILE_ARGS    += -DFUNCTIONAL
COMPILE_ARGS    += -DSIM
# Cell models for the PDK in $(PDK) (ihp-sg13cmos5l or ihp-sg13g2), e.g. sg13cmos5l_stdcell.v
PDK ?= ihp-sg13cmos5l
PDK_CELL_PREFIX = $(patsubst ihp-%,%,$(PDK))
PDK_LIBS_REF = $(PDK_ROOT)/$(PDK)/libs.ref
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_io/verilog/$(PDK_CELL_PREFIX)_io.v
# Newer PDK versions ship the UDP (user-defined primitive) models in a separate file
VERILOG_SOURCES += $(wildcard $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_udp.v)
VERILOG_SOURCES += $(PDK_LIBS_REF)/$(PDK_CELL_PREFIX)_stdcell/verilog/$(PDK_CELL_PREFIX)_stdcell.v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

# Allow sharing configuration between design and testbench via `include`:
COMPILE_ARGS 		+= -I$(SRC_DIR)

# Include the testbench sources:
VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test,test_regressions,test_crc,test_protocols,test_buffers,test_library,test_frame_guard
ifneq ($(GATES),yes)
# Whole images, full-length frames over SPI, and milliseconds of radio field: too long for the gate-level run.
COCOTB_TEST_MODULES := $(COCOTB_TEST_MODULES),test_loader,test_buffers_long,test_rfid
endif

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim

# Framing latency benchmark: writes output/bench.{json,csv,md}. See bench.py.
# `make -j4 bench` runs the shards at once; the results do not depend on it.
BENCH_SHARDS = bench-crc bench-crc_errors bench-wire_format,tx,tx_burst,rx,pin_forward bench-crc_starved,tx_host_load,loopback,cross_trigger
.PHONY: bench $(BENCH_SHARDS)
$(BENCH_SHARDS): bench-%:
	BENCH_ONLY=$* $(MAKE) COCOTB_TEST_MODULES=bench SIM_BUILD=sim_build/$@ COCOTB_RESULTS_FILE=results_$@.xml FST=
	python3 -m cocotb_tools.check_results results_$@.xml
bench: $(BENCH_SHARDS)
	python3 ../scripts/bench_report.py --raw output/bench --info ../info.yaml --out output
