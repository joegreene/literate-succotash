# Archived macOS C/ASM Prototypes

These files are historical pre-`Makefile` prototypes from earlier macOS port experiments and are kept for reference only:

- `mac_c_build_work.sh` — old manual `nasm -f macho64` + `gcc` build script
- `mac_c_computehsum.asm` — early Mach-O AVX kernel using manual `_computehsum` symbol naming and `mov rax, <label>` workarounds before `default rel` was added
- `mac_c_asm_time.asm` — early Mach-O `rdtsc` helper using manual `_gettime` symbol naming

Modern macOS (`Darwin` / `macho64`) builds are handled directly by the root `Makefile` using `src/` with `default rel` and `nasm -f macho64 --prefix _`.
