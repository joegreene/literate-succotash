# PR #1 Review & Grill Guide (`literate-succotash`)

**Commit:** `ccd1d668` — *Add AVX-512 implementation, mac support, bug fixes, and general cleanup (#1)*  
**Files changed (11):** `.gitignore`, `Makefile`, `README.md`, `build_work.sh`, `clean_dir.sh`, `misc/README.md`, `src/asm_time.asm`, `src/avx/computehsum.asm`, `src/avx512/computehsum.asm`, `src/computehsum.asm` (deleted/moved), `src/cppdriver.cpp`

> **How to use this in the Gemini mobile app:**  
> Upload or paste this document into Gemini and say:  
> *"Grill me one question at a time from the Question Bank below. Wait for my answer before grading it against the Reference Key, ask follow-up questions if I miss nuance, and track my score."*

---

## Part 1: Full Walkthrough of What Changed

### 1. Reorganized AVX & Added AVX-512 Assembly

#### `src/avx/computehsum.asm` (moved from `src/computehsum.asm`)
- **256-bit `ymm` kernel (4 `double`s per iteration):**
  - Uses `default rel` so symbol references (`[numerators]`, `[adddenominatorsby]`, `[increment]`, `[one]`) use RIP-relative addressing, making the object file Position-Independent Executable (PIE) safe on both Linux and macOS without `-no-pie` or register-load workarounds.
  - Preserves pure AVX1 stack broadcast (`push qword 0` → `vcvtsi2sd` → `vmovsd` → `vbroadcastsd ymm14, [rsp]` → `pop rax`) because AVX1 `vbroadcastsd` only accepts a memory operand (register-to-YMM broadcast requires AVX2).
  - **Exact range handling (no overshoot):** Computes `rcx = end - start + 1`, runs `.vec_loop` while `rcx >= 4`, horizontally reduces `ymm12` (`vhaddpd` + `vextractf128` + `vaddsd`), and handles the remaining `0..3` terms in `.scalar_tail` (`vdivsd` + `vaddsd`).
  - **Fixed `*final_term` bug:** Previously `movsd [rdx], xmm11` wrote lane 0 of `ymm11` (not `1 / end`). Now `.store_final_term` explicitly computes `1.0 / end` (or `0.0` for empty `start > end`) when `rdx != nullptr`.
  - **Clean exit & ELF stack note:** Calls `vzeroupper` before `restoregpr`/`ret` to avoid AVX-to-SSE transition penalties, and emits `section .note.GNU-stack noalloc noexec nowrite progbits` guarded by `%ifidn __OUTPUT_FORMAT__, elf64` so GNU `ld` doesn't emit an executable-stack deprecation warning.

#### `src/avx512/computehsum.asm` (new)
- **512-bit `zmm` kernel (8 `double`s per ZMM register):**
  - Aligns constants on a 64-byte boundary (`align 64`).
  - Uses AVX-512F `vbroadcastsd zmm14, xmm14` directly without a stack slot.
  - **4× unrolled main loop (`.vec32_loop`, 32 `double`s/iter):** Uses 4 independent denominator vectors (`zmm14`, `zmm19`, `zmm20`, `zmm21`) and 4 independent partial-sum accumulators (`zmm12`, `zmm16`, `zmm17`, `zmm18`, zeroed with pure AVX-512F `vpxorq`) to overlap high-latency, non-pipelined `vdivpd` execution.
  - **Multi-stage tail:** Merges the 4 accumulators into `zmm12`, processes `8..31` leftover terms in `.vec8_loop`, reduces 8 lanes → 1 scalar (`vextractf64x4` → `vaddpd ymm` → `vextractf128` → `vaddpd xmm` → `vhaddpd`), finishes `0..7` terms in `.scalar_tail`, writes `1.0 / end` to `*final_term`, and calls `vzeroupper`.

---

### 2. Timing Helper ABI Fix (`src/asm_time.asm`)
- **Saved/restored `rbx`:** `cpuid` writes to `eax`, `ebx`, `ecx`, and `edx`, and `rbx` is **callee-saved** in the System V AMD64 ABI. Wrapping `cpuid` + `rdtsc` with `push rbx` / `pop rbx` prevents register corruption under `-O3`.
- Removed the stray `mov rdi, rax` (return value is already `rax`) and added the `%ifidn __OUTPUT_FORMAT__, elf64` `.note.GNU-stack` section.

---

### 3. Multithreaded C++ Driver (`src/cppdriver.cpp`)
- **Dynamic threading & exact range partitioning:**
  - Replaced hardcoded `THREAD_COUNT = 6` with `std::thread::hardware_concurrency()`, `std::vector`, and optional CLI arguments `[term_count [thread_count]]` (keeping interactive `cin` prompt when no `term_count` is passed).
  - Uses `std::launch::async` explicitly so `std::async` cannot defer tasks onto the calling thread.
  - Distributes `term_count % active_threads` remainder terms across the first `remainder` threads (`base_length + (i < remainder ? 1 : 0)`), and removed `remove_overadd()` since assembly handles exact boundaries.
- **Accurate timing & readable formatting:**
  - Replaced `rdtsc` × hardcoded `CPU_CLOCK_RATE` with `std::chrono::steady_clock` (because modern CPUs use an invariant TSC fixed near base clock rather than dynamic boost clocks like Zen 5's ~5.27 GHz).
  - Retained `gettime()` for diagnostic invariant TSC reference ticks and added `format_u64()` for comma-separated counters.
- **UB fix & structured output:**
  - Replaced strict-aliasing-violating `*(reinterpret_cast<uint64_t*>(&harmonic_sum))` with `std::memcpy`.
  - Added `-DHSUM_ISA` build-time label (`"avx"` / `"avx512"`) and `--json`, `--csv`, and `--help` CLI options.

---

### 4. Cross-Platform Build System & Scripts
- **`Makefile` (new):**
  - Separates build outputs into `build/common/`, `build/avx/`, and `build/avx512/` and compiles `cppdriver.cpp` per backend with `-DHSUM_ISA`.
  - Detects host OS/arch via `UNAME_S` and `UNAME_M`:
    - **Linux:** `nasm -f elf64`, `g++ -m64 -O3 -Wall -Wextra -std=c++11 -pthread`, defaults to `avx512` (`hsum_avx512.out`).
    - **macOS (`Darwin`):** `nasm -f macho64 --prefix _`, `clang++ -arch x86_64 -O3`, defaults to `avx` (`hsum_avx.out`), with a `Darwin-arm64` note that Rosetta 2 does not support AVX-512.
- **`build_work.sh` & `clean_dir.sh`:** Delegate directly to `make` (honoring OS default when called with no arguments).

---

### 5. Docs, Hygiene & Observed 9800X3D Benchmark
- **`README.md`:** Updated build requirements (Linux & macOS/M4 Pro), `make` / `./build_work.sh` usage, and `--json` / `--csv` examples.
- **`misc/README.md`:** Annotated the archived pre-`Makefile` macOS prototypes while keeping them in the repo.
- **`.gitignore`:** Added `build/` and `*.lis`.
- **Verified 9800X3D `H(1,000,000,000,000)` benchmark:**
  - `hsum_avx.out` (8 threads): `23.955 s` (`41.744 Gterms/s`)
  - `hsum_avx512.out` (8 threads): `12.142 s` (`82.358 Gterms/s` — **1.97× speedup**)
  - `hsum_avx512.out` (16 threads): `12.212 s` (`81.885 Gterms/s`)

---

## Part 2: Grill Me — Question Bank

1. **Unrolling & `vdivpd`:** Why does `src/avx512/computehsum.asm` run 4 independent `zmm` accumulator/denominator streams (`32` doubles/iter) instead of 1 `zmm` stream (`8` doubles/iter)?
2. **8 vs. 16 threads on 9800X3D:** In the 1-trillion-term benchmark, why did `8` threads (`12.142 s`) slightly outperform `16` threads (`12.212 s`) even though the CPU reports 16 hardware threads?
3. **AMD Zen 5 vs. Intel AVX-512 clocks:** How does the Ryzen 7 9800X3D handle clock speeds during AVX-512 workloads compared to older Intel AVX-512 CPUs?
4. **AVX1 vs. AVX-512F instructions:** Why does `src/avx/computehsum.asm` bounce `xmm14` through `[rsp]` for `vbroadcastsd`, and why does `src/avx512/computehsum.asm` use `vpxorq` instead of `vxorpd` to zero `zmm` registers?
5. **AVX-to-SSE penalty & reduction:** Walk through how `zmm12` (8 doubles) is reduced to a scalar in `xmm0`, and why `vzeroupper` is placed before `ret`.
6. **System V AMD64 ABI (`asm_time.asm`):** Why was omitting `push rbx` / `pop rbx` around `cpuid` a bug even though `gettime()` takes no arguments and returns in `rax`?
7. **Timing (`rdtsc` vs. `steady_clock`):** Why does `elapsed_tsc * 10 / hardcoded_clock_rate` fail to give accurate wall-clock time on modern boost CPUs?
8. **C++ correctness (`cppdriver.cpp`):** What bugs were fixed by (a) adding `std::launch::async`, (b) replacing `*(reinterpret_cast<uint64_t*>(&harmonic_sum))` with `std::memcpy`, and (c) moving tail handling into assembly?
9. **macOS (`macho64`) portability:** What do `default rel`, `--prefix _`, and `%ifidn __OUTPUT_FORMAT__, elf64` each solve when building on Linux vs. macOS?
10. **Apple Silicon (M4 Pro) caveat:** Why does `Makefile` default to `avx` on `Darwin` and warn on `Darwin-arm64` for `avx512`?

---

## Part 3: Reference Key (for Self-Check or Grading)

1. **`vdivpd` is high-latency and non-pipelined** (unlike `vaddpd`/`vfmadd`); 4 independent dependency chains let the out-of-order engine overlap divisions and reduce loop overhead by 4×.
2. **Divider contention & PB2 boost headroom:** SMT pairs on a single physical core share FPU divider resources, so 16 threads contend on dividers while 8 threads (1 per core) avoid contention and stay within favorable power/thermal boost headroom.
3. **No fixed Intel-style AVX-512 frequency cliff:** Zen 5 has a native 512-bit datapath (unlike Zen 4's double-pumped 256-bit path) and scales clocks dynamically via Precision Boost 2 (`PPT`/`TDC`/`EDC`/thermals) rather than fixed AVX-512 offset buckets.
4. **ISA compatibility:** AVX1 `vbroadcastsd ymm, m64` only supports memory operands (`ymm, xmm` requires AVX2); `vpxorq zmm` only needs baseline **AVX-512F**, whereas `vxorpd zmm` requires **AVX-512DQ**.
5. **Reduction & `vzeroupper`:** `vextractf64x4` folds upper 256 bits into lower 256 (`vaddpd ymm`), `vextractf128` folds upper 128 into lower 128 (`vaddpd xmm`), and `vhaddpd` sums the final two lanes into `xmm0[0]`. `vzeroupper` clears upper YMM/ZMM bits of `0..15` so subsequent scalar/SSE code doesn't pay a state-transition penalty.
6. **ABI contract:** `rbx` is callee-saved under System V AMD64 ABI, and `cpuid` unconditionally overwrites `ebx`/`rbx`; under `-O3`, the caller assumes `rbx` is unchanged across `gettime()`.
7. **Invariant TSC:** Modern x86 CPUs run `rdtsc` at a constant reference frequency independent of dynamic boost clocks (and sleep states), so TSC ticks don't equal core clock cycles at 5.2+ GHz.
8. **C++ fixes:** (a) Without `std::launch::async`, `std::async` may execute lazily on the calling thread (`std::launch::deferred`) instead of concurrently; (b) dereferencing a `uint64_t*` pointing to a `double` violates C++ strict-aliasing rules (UB under `-O3`); (c) exact per-thread ranges + scalar assembly tails eliminate dropped remainder terms (`term_count % threads`) and per-thread overshoot errors.
9. **Mach-O vs. ELF:** `default rel` enables RIP-relative addressing (PIE-safe without `mov rax, label` workarounds), `--prefix _` adds Mach-O's required leading underscore (`_computehsum`, `_gettime`), and `%ifidn __OUTPUT_FORMAT__, elf64` restricts `.note.GNU-stack` to Linux ELF where GNU `ld` expects it.
10. **M4 Pro / Rosetta 2:** Most Intel Macs lack AVX-512, and on Apple Silicon (`arm64`), `-arch x86_64` runs under Rosetta 2, which supports AVX/AVX2 (macOS 15+) but **not** AVX-512.
