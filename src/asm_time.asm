;Author information
;  Author name: Joseph Greene
;Project information
;  Project title: Harmonic Series Calculator
;  Purpose: Read the x86-64 time-stamp counter (TSC) with instruction serialization.
;  Status: Complete
;  Project files: cppdriver.cpp, computehsum.asm, asm_time.asm, general-macros.inc
;Module information
;  File name: src/asm_time.asm
;  This module's call name: gettime
;  Language: X86-64
;  Syntax: Intel (NASM)
;  Purpose: Read the 64-bit hardware time-stamp counter (TSC) safely under System V AMD64 ABI.
;
;========== Global declarations ===========================================================================================================================================

global gettime                                              ;Make this function callable by C/C++ code

segment .data                                               ;Initialized data are declared here
;Nothing here

segment .bss                                                ;Uninitialized data here
;Nothing here

;===== Begin executable instructions here =================================================================================================================================

segment .text                                               ;Place executable instructions in this segment

gettime:                                                    ;Entry point. Execution begins here.

;==========================================================================================================================================================================
;===== Read serialized time-stamp counter =================================================================================================================================
;==========================================================================================================================================================================

push       rbx                                              ;Save callee-saved rbx (cpuid overwrites eax, ebx, ecx, edx)

xor        eax, eax                                         ;Select CPUID leaf 0 for serializing instruction execution
cpuid                                                       ;Serialize instruction stream before reading TSC
rdtsc                                                       ;Read 64-bit TSC into edx (upper 32 bits) and eax (lower 32 bits)

shl        rdx, 32                                          ;Shift upper 32 bits of TSC into upper half of rdx
or         rax, rdx                                         ;Combine upper and lower 32 bits into 64-bit return value rax

pop        rbx                                              ;Restore callee-saved rbx per System V AMD64 ABI
ret                                                         ;Return 64-bit TSC value in rax to caller

%ifidn __OUTPUT_FORMAT__, elf64                             ;Mark stack non-executable on Linux ELF targets
section .note.GNU-stack noalloc noexec nowrite progbits     ;Prevent GNU ld executable-stack deprecation warning
%endif
