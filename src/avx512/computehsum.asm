;Author information
;  Author name: Joseph Greene
;Project information
;  Project title: Harmonic Series Calculator
;  Purpose: To compute the harmonic sum of a range of integers using 512-bit AVX-512.
;  Status: Complete
;  Project files: cppdriver.cpp, avx512/computehsum.asm, asm_time.asm, general-macros.inc
;Module information
;  File name: src/avx512/computehsum.asm
;  This module's call name: computehsum
;  Language: X86-64
;  Syntax: Intel (NASM)
;  Purpose: Compute the harmonic sum of integers in [start, end] using 512-bit AVX-512 (8 doubles/ZMM),
;           4x unrolled (32 doubles/iter) to overlap vdivpd latency, with an 8-wide cleanup loop
;           and scalar tail for exact range boundaries.
;
;========== Global declarations ===========================================================================================================================================

default rel                                                 ;Use RIP-relative addressing by default (PIE-compatible)

%include "general-macros.inc"                               ;Include GPR backup/restore macros

global computehsum                                          ;Make this function callable by C/C++ code

segment .data                                               ;Initialized data are declared here

align 64                                                    ;Align 512-bit vector constants on a 64-byte cache-line boundary
numerators        dq 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0 ;Eight 1.0 numerator lanes for ZMM division
adddenominatorsby dq 0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0 ;Offsets added to initial start denominator per ZMM lane
increment8        dq 8.0, 8.0, 8.0, 8.0, 8.0, 8.0, 8.0, 8.0 ;Step vector for single-ZMM (8-wide) cleanup loop
increment32       dq 32.0, 32.0, 32.0, 32.0, 32.0, 32.0, 32.0, 32.0 ;Step vector for 4x-unrolled (32-wide) main loop
one               dq 1.0                                    ;Scalar numerator 1.0 for tail terms and final_term

segment .bss                                                ;Place uninitialized data here

align 16                                                    ;Keep BSS section aligned
;Nothing in here

;===== Begin executable instructions here =================================================================================================================================

segment .text                                               ;Place executable instructions in this segment

computehsum:                                                ;Entry point. Execution begins here.

;================= Back up section ========================================================================================================================================
backupgpr                                                   ;Macro to back up general-purpose registers and flags

;==========================================================================================================================================================================
;===== Begin the application here: compute harmonic sum over [start, end] =================================================================================================
;==========================================================================================================================================================================

;Preconditions (System V AMD64 ABI):
;  rdi = start (uint64_t, 1-based inclusive)
;  rsi = end   (uint64_t, inclusive)
;  rdx = final_term (double*, output pointer for 1.0 / end)
;Postconditions:
;  xmm0 = harmonic sum from start to end
;  *final_term = 1.0 / end (or 0.0 if start > end), when rdx != nullptr

;Register map during 4x-unrolled AVX-512 loop (32 doubles/iter):
;  zmm15             = numerators   [1.0 x 8]
;  zmm14,19,20,21    = denominators [k+0..7], [k+8..15], [k+16..23], [k+24..31]
;  zmm13             = increment32  [32.0 x 8]
;  zmm25             = increment8   [8.0 x 8]
;  zmm12,16,17,18    = 4 independent partial sum accumulators
;  zmm11,22,23,24    = 4 temporary reciprocal vectors

vxorpd     xmm0, xmm0, xmm0                                 ;Zero-out total scalar sum accumulator in xmm0
cmp        rdi, rsi                                         ;Check if start > end (empty range)
ja         .empty_range                                     ;Jump to empty handler if nothing to compute

mov        rcx, rsi                                         ;Copy end index into rcx to compute term count
sub        rcx, rdi                                         ;Compute (end - start)
inc        rcx                                              ;rcx now holds total number of terms to sum (>= 1)

cmp        rcx, 8                                           ;Check if at least one full 8-lane ZMM chunk exists
jb         .scalar_tail                                     ;Skip vector setup when fewer than 8 terms remain

vmovupd    zmm15, [numerators]                              ;Load eight 1.0 numerators into zmm15
vxorpd     xmm14, xmm14, xmm14                              ;Clear xmm14 before integer-to-double conversion
vcvtsi2sd  xmm14, xmm14, rdi                                ;Convert integer start value in rdi to double in xmm14
vbroadcastsd zmm14, xmm14                                   ;Broadcast start double across all 8 lanes of zmm14 (AVX-512F)
vaddpd     zmm14, zmm14, [adddenominatorsby]                ;Initialize zmm14 to [start+7 .. start+0]
vmovupd    zmm25, [increment8]                              ;Load [8.0 x 8] step vector into zmm25
vpxorq     zmm12, zmm12, zmm12                              ;Zero-out primary 8-lane partial sum accumulator zmm12

cmp        rcx, 32                                          ;Check if enough terms remain for 4x-unrolled 32-wide loop
jb         .vec8_check                                      ;Jump to 8-wide loop if fewer than 32 terms remain

;======== Initialize 3 additional independent ZMM streams (for 32 doubles/iter) ===========================================================================================

vmovupd    zmm13, [increment32]                             ;Load [32.0 x 8] step vector into zmm13
vpxorq     zmm16, zmm16, zmm16                              ;Zero-out 2nd partial sum accumulator zmm16
vpxorq     zmm17, zmm17, zmm17                              ;Zero-out 3rd partial sum accumulator zmm17
vpxorq     zmm18, zmm18, zmm18                              ;Zero-out 4th partial sum accumulator zmm18
vaddpd     zmm19, zmm14, zmm25                              ;Initialize stream 2 denominators: [start+8 .. start+15]
vaddpd     zmm20, zmm19, zmm25                              ;Initialize stream 3 denominators: [start+16 .. start+23]
vaddpd     zmm21, zmm20, zmm25                              ;Initialize stream 4 denominators: [start+24 .. start+31]

.vec32_loop:                                                ;Main 4x-unrolled AVX-512 loop (overlaps vdivpd latency)
  vdivpd   zmm11, zmm15, zmm14                              ;Stream 1: compute 8 reciprocals 1.0 / zmm14
  vdivpd   zmm22, zmm15, zmm19                              ;Stream 2: compute 8 reciprocals 1.0 / zmm19
  vdivpd   zmm23, zmm15, zmm20                              ;Stream 3: compute 8 reciprocals 1.0 / zmm20
  vdivpd   zmm24, zmm15, zmm21                              ;Stream 4: compute 8 reciprocals 1.0 / zmm21

  vaddpd   zmm12, zmm12, zmm11                              ;Stream 1: accumulate reciprocals into zmm12
  vaddpd   zmm16, zmm16, zmm22                              ;Stream 2: accumulate reciprocals into zmm16
  vaddpd   zmm17, zmm17, zmm23                              ;Stream 3: accumulate reciprocals into zmm17
  vaddpd   zmm18, zmm18, zmm24                              ;Stream 4: accumulate reciprocals into zmm18

  vaddpd   zmm14, zmm14, zmm13                              ;Stream 1: advance denominators by 32.0
  vaddpd   zmm19, zmm19, zmm13                              ;Stream 2: advance denominators by 32.0
  vaddpd   zmm20, zmm20, zmm13                              ;Stream 3: advance denominators by 32.0
  vaddpd   zmm21, zmm21, zmm13                              ;Stream 4: advance denominators by 32.0

  add      rdi, 32                                          ;Advance integer term cursor by 32
  sub      rcx, 32                                          ;Decrement remaining term count by 32
  cmp      rcx, 32                                          ;Check if another full 32-term block remains
  jae      .vec32_loop                                      ;Continue unrolled loop while rcx >= 32

vaddpd     zmm12, zmm12, zmm16                              ;Combine stream 1 and stream 2 accumulators
vaddpd     zmm17, zmm17, zmm18                              ;Combine stream 3 and stream 4 accumulators
vaddpd     zmm12, zmm12, zmm17                              ;Merge all 4 partial sum accumulators into zmm12

;======== 8-wide AVX-512 cleanup loop for remaining 8..31 terms ===========================================================================================================

.vec8_check:                                                ;Check if any 8-wide chunks remain
  cmp      rcx, 8                                           ;Compare remaining count against 8 lanes
  jb       .reduce_zmm                                      ;Skip 8-wide loop if fewer than 8 terms remain

.vec8_loop:                                                 ;Single-ZMM 8-wide cleanup loop
  vdivpd   zmm11, zmm15, zmm14                              ;Compute 8 reciprocals: zmm11 = 1.0 / zmm14
  vaddpd   zmm12, zmm12, zmm11                              ;Accumulate 8 reciprocals into zmm12
  vaddpd   zmm14, zmm14, zmm25                              ;Advance all 8 denominator lanes by 8.0
  add      rdi, 8                                           ;Advance integer term cursor by 8
  sub      rcx, 8                                           ;Decrement remaining term count by 8
  cmp      rcx, 8                                           ;Check if another 8-term chunk remains
  jae      .vec8_loop                                       ;Continue 8-wide loop while rcx >= 8

;======== Reduce 8-lane zmm12 partial sums into scalar xmm0 ===============================================================================================================

.reduce_zmm:                                                ;Horizontal reduction of 8 doubles in zmm12
  vextractf64x4 ymm1, zmm12, 1                              ;Extract upper 256 bits (lanes 4..7) of zmm12 into ymm1
  vaddpd   ymm0, ymm12, ymm1                                ;Sum upper and lower 256-bit halves into ymm0 (4 lanes)
  vextractf128 xmm1, ymm0, 1                                ;Extract upper 128 bits (lanes 2..3) of ymm0 into xmm1
  vaddpd   xmm0, xmm0, xmm1                                 ;Sum upper and lower 128-bit halves into xmm0 (2 lanes)
  vhaddpd  xmm0, xmm0, xmm0                                 ;Horizontally add both lanes into low lane of xmm0

;======== Scalar tail loop for remaining 0..7 terms =======================================================================================================================

.scalar_tail:                                               ;Label for scalar remainder handling
  test     rcx, rcx                                         ;Check if any remaining terms exist (rcx > 0)
  jz       .store_final_term                                ;Skip scalar loop when rcx == 0
  vmovsd   xmm3, [one]                                      ;Load scalar 1.0 numerator into xmm3
  vxorpd   xmm1, xmm1, xmm1                                 ;Clear xmm1 to avoid false dependency on vcvtsi2sd

.scalar_loop:                                               ;Loop over 1..7 remaining terms
  vcvtsi2sd xmm1, xmm1, rdi                                 ;Convert current integer denominator rdi to double
  vdivsd   xmm2, xmm3, xmm1                                 ;Compute scalar reciprocal 1.0 / rdi
  vaddsd   xmm0, xmm0, xmm2                                 ;Accumulate scalar reciprocal into xmm0
  inc      rdi                                              ;Advance denominator cursor by 1
  dec      rcx                                              ;Decrement remaining term count by 1
  jnz      .scalar_loop                                     ;Repeat while remaining terms exist

;======== Write exact final_term (1.0 / end) to caller pointer ============================================================================================================

.store_final_term:                                          ;Label for storing final term
  test     rdx, rdx                                         ;Check if caller provided a non-null final_term pointer
  jz       .done                                            ;Skip store if rdx is null
  vxorpd   xmm1, xmm1, xmm1                                 ;Clear xmm1 before converting rsi
  vcvtsi2sd xmm1, xmm1, rsi                                 ;Convert end integer (rsi) to double
  vmovsd   xmm2, [one]                                      ;Load scalar 1.0 numerator into xmm2
  vdivsd   xmm2, xmm2, xmm1                                 ;Compute exact final term 1.0 / end
  vmovsd   [rdx], xmm2                                      ;Store final term at *final_term
  jmp      .done                                            ;Proceed to clean exit

.empty_range:                                               ;Handle start > end safely
  test     rdx, rdx                                         ;Check if caller provided a non-null final_term pointer
  jz       .done                                            ;Skip store if rdx is null
  vmovsd   [rdx], xmm0                                      ;Store 0.0 at *final_term for empty range

;==========================================================================================================================================================================
;===== Component Restore ==================================================================================================================================================
;==========================================================================================================================================================================

.done:                                                      ;Common exit label
  vzeroupper                                                ;Zero upper ZMM0..ZMM15 state to avoid AVX-SSE transition penalties
  restoregpr                                                ;Macro to restore general-purpose registers and flags
  ret                                                       ;Return harmonic sum in xmm0 to caller

%ifidn __OUTPUT_FORMAT__, elf64                             ;Mark stack non-executable on Linux ELF targets
section .note.GNU-stack noalloc noexec nowrite progbits     ;Prevent GNU ld executable-stack deprecation warning
%endif
