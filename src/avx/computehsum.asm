;Author information
;  Author name: Joseph Greene
;  Author email: joeisgreene@csu.fullerton.edu
;  Author location: CSUF
;Project information
;  Project title: Harmonic Series Calculator
;  Purpose: To compute the harmonic sum of a range of integers using 256-bit AVX.
;           Mainly, this program is a means to test processor performance and optimize speed.
;  Status: Complete
;  Project files: cppdriver.cpp, avx/computehsum.asm, asm_time.asm, general-macros.inc
;Module information
;  File name: src/avx/computehsum.asm
;  This module's call name: computehsum
;  Language: X86-64
;  Syntax: Intel (NASM)
;  Purpose: Compute the harmonic sum of integers in [start, end] using 256-bit AVX (4 doubles/iter)
;           plus a scalar tail for ranges not divisible by 4.
;
;========== Global declarations ===========================================================================================================================================

default rel                                                 ;Use RIP-relative addressing by default (PIE-compatible)

%include "general-macros.inc"                               ;Include GPR backup/restore macros

global computehsum                                          ;Make this function callable by C/C++ code

segment .data                                               ;Initialized data are declared here

align 32                                                    ;Align 256-bit vector constants on a 32-byte boundary
numerators        dq 1.0, 1.0, 1.0, 1.0                     ;Numerator values for 4-wide AVX reciprocal calculation
adddenominatorsby dq 0.0, 1.0, 2.0, 3.0                     ;Offsets added to initial start denominator per AVX lane
increment         dq 4.0, 4.0, 4.0, 4.0                     ;Values to increment each denominator lane by per iteration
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

;Register map during 4-wide AVX loop:
;  ymm15 = numerators    = [  1.0  |   1.0   |   1.0   |   1.0   ]
;  ymm14 = denominators  = [ k+3.0 |  k+2.0  |  k+1.0  |  k+0.0  ]
;  ymm13 = increments    = [  4.0  |   4.0   |   4.0   |   4.0   ]
;  ymm12 = partial sums  = [  s3   |   s2    |   s1    |   s0    ]
;  ymm11 = reciprocals   = [ 1/(k+3) | 1/(k+2) | 1/(k+1) | 1/k   ]

vxorpd     xmm0, xmm0, xmm0                                 ;Zero-out total scalar sum accumulator in xmm0
cmp        rdi, rsi                                         ;Check if start > end (empty range)
ja         .empty_range                                     ;Jump to empty handler if nothing to compute

mov        rcx, rsi                                         ;Copy end index into rcx to compute term count
sub        rcx, rdi                                         ;Compute (end - start)
inc        rcx                                              ;rcx now holds total number of terms to sum (>= 1)

cmp        rcx, 4                                           ;Check if at least one full 4-lane AVX chunk exists
jb         .scalar_tail                                     ;Skip vector setup when fewer than 4 terms remain

vmovupd    ymm15, [numerators]                              ;Load [1.0, 1.0, 1.0, 1.0] numerator vector into ymm15

push       qword 0                                          ;Reserve a stack qword for AVX1 memory-to-YMM broadcast
vcvtsi2sd  xmm14, xmm14, rdi                                ;Convert integer start value in rdi to double in xmm14
vmovsd     [rsp], xmm14                                     ;Write converted start double onto the stack
vbroadcastsd ymm14, [rsp]                                   ;Broadcast start double across all 4 lanes of ymm14
pop        rax                                              ;Reclaim temporary stack qword

vaddpd     ymm14, ymm14, [adddenominatorsby]                ;Initialize lanes to [start+3, start+2, start+1, start]
vmovupd    ymm13, [increment]                               ;Load [4.0, 4.0, 4.0, 4.0] step vector into ymm13
vxorpd     ymm12, ymm12, ymm12                              ;Zero-out the 4-lane partial sum accumulator ymm12

.vec_loop:                                                  ;Main 4-wide AVX loop
  vdivpd   ymm11, ymm15, ymm14                              ;Compute 4 reciprocals: ymm11 = 1.0 / ymm14
  vaddpd   ymm12, ymm12, ymm11                              ;Accumulate 4 reciprocals into ymm12
  vaddpd   ymm14, ymm14, ymm13                              ;Advance all 4 denominator lanes by 4.0
  add      rdi, 4                                           ;Advance integer term cursor by 4
  sub      rcx, 4                                           ;Decrement remaining term count by 4
  cmp      rcx, 4                                           ;Check if at least 4 terms remain
  jae      .vec_loop                                        ;Continue vector loop while rcx >= 4

;======== Reduce 4-lane ymm12 partial sums into scalar xmm0 ===============================================================================================================

vhaddpd    ymm0, ymm12, ymm12                               ;Pairwise add adjacent lanes: [s3+s2 | s3+s2 | s1+s0 | s1+s0]
vextractf128 xmm2, ymm0, 1                                  ;Extract upper 128-bit half [s3+s2 | s3+s2] into xmm2
vaddsd     xmm0, xmm0, xmm2                                 ;Add upper half scalar sum into low lane of xmm0

;======== Scalar tail loop for remaining 0..3 terms =======================================================================================================================

.scalar_tail:                                               ;Label for scalar remainder handling
  test     rcx, rcx                                         ;Check if any remaining terms exist (rcx > 0)
  jz       .store_final_term                                ;Skip scalar loop when rcx == 0
  vmovsd   xmm3, [one]                                      ;Load scalar 1.0 numerator into xmm3
  vxorpd   xmm1, xmm1, xmm1                                 ;Clear xmm1 to avoid false dependency on vcvtsi2sd

.scalar_loop:                                               ;Loop over 1..3 remaining terms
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
  vzeroupper                                                ;Zero upper YMM state to avoid AVX-SSE transition penalties
  restoregpr                                                ;Macro to restore general-purpose registers and flags
  ret                                                       ;Return harmonic sum in xmm0 to caller

%ifidn __OUTPUT_FORMAT__, elf64                             ;Mark stack non-executable on Linux ELF targets
section .note.GNU-stack noalloc noexec nowrite progbits     ;Prevent GNU ld executable-stack deprecation warning
%endif
