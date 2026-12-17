# literate-succotash

![alt text](https://en.wikipedia.org/api/rest_v1/media/math/render/svg/4e15948216b708718574eb69a79d049a3701ba92 "Harmonic Sum (image from Wikipedia)")

`literate-succotash` is an efficient harmonic sum calculator written in C/C++, targeting Intel x86-64 processors with the AVX instruction set included. It focuses specifically on computing large positive N-values (e.g. in the billions) of the harmonic sum in a quick amount of time.

## Purpose

Although this project initially started out as a homework assignment for an assembly class, it eventually evolved into an exercise to do the following:

- See really big positive integers
- Become better acquainted with multithreading (in C and C++)
- Improve my x86-64 assembly programming skills
- Understanding clock cycle counts (and ultimately optimizing to a crazy degree for fun)

### Build Requirements

- **Linux:**
  - An x86-64 CPU with AVX (`avx` target) or AVX-512F (`avx512` target)
  - `nasm` (2.15+ recommended for AVX-512)
  - `g++`
  - `make`
- **macOS (`Darwin` / `macho64`):**
  - An Intel x86-64 Mac (or Apple Silicon running macOS 15+ with Rosetta 2 for `avx`; Rosetta 2 does not support `avx512`)
  - Homebrew `nasm` (`brew install nasm`, since older Xcode CLT `nasm` versions lack AVX/AVX-512 support)
  - `clang++` and `make` (Xcode Command Line Tools)

### Usage

The primary build flow uses `make` (or `./build_work.sh`, which delegates to `make`):

```bash
make            # Builds default target (hsum_avx512.out on Linux, hsum_avx.out on macOS)
make avx        # Builds hsum_avx.out (256-bit AVX)
make avx512     # Builds hsum_avx512.out (512-bit AVX-512)
make all        # Builds both hsum_avx.out and hsum_avx512.out
make clean      # Removes build artifacts and binaries
make help       # Shows detected OS/arch and available targets
```

Run interactively or pass `[term_count [thread_count]]` and optional `--json` / `--csv` flags on the command line:

```bash
./hsum_avx512.out 1000000000
./hsum_avx512.out 1000000000 8
./hsum_avx512.out 1000000000 8 --json
./hsum_avx512.out 1000000000 8 --csv
```

### Archive (`misc/`)

The [misc/](misc/) directory holds historical pre-`Makefile` macOS C/ASM prototypes kept for reference (see [misc/README.md](misc/README.md)). The unified [Makefile](Makefile) and `src/` files replace them with RIP-relative (`default rel`) and `--prefix _` Mach-O support.

### Future Plans

- Add automated tests
- Expand benchmarks across CPUs and thread counts
