# ==============================================================================
# Makefile for literate-succotash (Harmonic Series Calculator)
#
# Supports Linux (elf64) and macOS (macho64 / x86_64).
#
# Targets:
#   make           -> builds default target (avx512 on Linux, avx on macOS)
#   make avx512    -> builds hsum_avx512.out (512-bit AVX-512 kernel)
#   make avx       -> builds hsum_avx.out    (256-bit AVX kernel)
#   make all       -> builds both hsum_avx.out and hsum_avx512.out
#   make clean     -> removes generated build artifacts and binaries
#   make help      -> prints usage information
# ==============================================================================

# Detect host OS and CPU architecture (can override with e.g. `make UNAME_S=Darwin`)
UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)

# Tools
NASM := nasm

ifeq ($(UNAME_S),Darwin)
  # macOS (Mach-O 64-bit, x86_64 slice for Intel Macs and Rosetta 2 on Apple Silicon)
  # --prefix _ adds the leading underscore required by Mach-O C/C++ symbol linkage.
  CXX       := clang++
  NASMFLAGS := -f macho64 --prefix _ -Ox -Isrc/
  CXXFLAGS  := -arch x86_64 -O3 -Wall -Wextra -std=c++11
  LDFLAGS   := -arch x86_64
  DEFAULT_TARGET := avx
else
  # Linux (ELF 64-bit)
  CXX       := g++
  NASMFLAGS := -f elf64 -Ox -Isrc/
  CXXFLAGS  := -m64 -O3 -Wall -Wextra -std=c++11 -pthread
  LDFLAGS   := -m64 -pthread
  DEFAULT_TARGET := avx512
endif

# Intermediate build directory (keeps source tree clean and separates backends)
BUILD_DIR  := build
COMMON_DIR := $(BUILD_DIR)/common
AVX_DIR    := $(BUILD_DIR)/avx
AVX512_DIR := $(BUILD_DIR)/avx512

# Shared object files
TIME_OBJ := $(COMMON_DIR)/asm_time.o

# Backend-specific object files and output binaries
AVX_CPP_OBJ    := $(AVX_DIR)/cppdriver.o
AVX512_CPP_OBJ := $(AVX512_DIR)/cppdriver.o
AVX_OBJ        := $(AVX_DIR)/computehsum.o
AVX512_OBJ     := $(AVX512_DIR)/computehsum.o
AVX_BIN        := hsum_avx.out
AVX512_BIN     := hsum_avx512.out

# Default target when running `make` with no arguments
.DEFAULT_GOAL := $(DEFAULT_TARGET)

# Phony targets do not correspond to real files on disk
.PHONY: all avx avx512 clean help

avx512: $(AVX512_BIN)
ifeq ($(UNAME_S)-$(UNAME_M),Darwin-arm64)
	@echo "Note: AVX-512 is not supported by Rosetta 2 on Apple Silicon; use 'make avx' (macOS 15+)."
endif

avx: $(AVX_BIN)

all: $(AVX_BIN) $(AVX512_BIN)

# Link final executables ($^ = all prerequisites, $@ = target name)
$(AVX_BIN): $(AVX_CPP_OBJ) $(TIME_OBJ) $(AVX_OBJ)
	$(CXX) $(LDFLAGS) -o $@ $^

$(AVX512_BIN): $(AVX512_CPP_OBJ) $(TIME_OBJ) $(AVX512_OBJ)
	$(CXX) $(LDFLAGS) -o $@ $^

# Compile C++ driver per backend so each binary embeds its ISA label
$(AVX_CPP_OBJ): src/cppdriver.cpp | $(AVX_DIR)
	$(CXX) $(CXXFLAGS) -DHSUM_ISA=\"avx\" -c -o $@ $<

$(AVX512_CPP_OBJ): src/cppdriver.cpp | $(AVX512_DIR)
	$(CXX) $(CXXFLAGS) -DHSUM_ISA=\"avx512\" -c -o $@ $<

# Assemble shared timing helper
$(TIME_OBJ): src/asm_time.asm | $(COMMON_DIR)
	$(NASM) $(NASMFLAGS) -l $(COMMON_DIR)/asm_time.lis -o $@ $<

# Assemble AVX (256-bit) harmonic sum kernel
$(AVX_OBJ): src/avx/computehsum.asm src/general-macros.inc | $(AVX_DIR)
	$(NASM) $(NASMFLAGS) -l $(AVX_DIR)/computehsum.lis -o $@ $<

# Assemble AVX-512 (512-bit) harmonic sum kernel
$(AVX512_OBJ): src/avx512/computehsum.asm src/general-macros.inc | $(AVX512_DIR)
	$(NASM) $(NASMFLAGS) -l $(AVX512_DIR)/computehsum.lis -o $@ $<

# Order-only rules to create build subdirectories when needed
$(COMMON_DIR) $(AVX_DIR) $(AVX512_DIR):
	mkdir -p $@

clean:
	rm -rf $(BUILD_DIR) *.o *.lis $(AVX_BIN) $(AVX512_BIN) hsum.out

help:
	@echo "Detected OS: $(UNAME_S) ($(UNAME_M)), default target: $(DEFAULT_TARGET)"
	@echo "Usage: make [target]"
	@echo ""
	@echo "Targets:"
	@echo "  avx512  Build $(AVX512_BIN) using 512-bit AVX-512 (default on Linux)"
	@echo "  avx     Build $(AVX_BIN) using 256-bit AVX (default on macOS)"
	@echo "  all     Build both $(AVX_BIN) and $(AVX512_BIN)"
	@echo "  clean   Remove build artifacts and executables"
	@echo "  help    Show this help message"
