*** Comments ***
Demonstrates that Renode's Cortex-M emulation currently delivers bus faults
imprecisely: the stacked PC in the exception frame does NOT point at the
faulting load/store instruction.

On real Cortex-M hardware a precise bus fault sets CFSR.PRECISERR and the
stacked PC equals the address of the faulting instruction so that the handler
can inspect or retry it.

This test uses a standalone BusFaultGenerator peripheral (compiled at runtime)
that pends a BusFault and -- when the host CortexM class exposes the method --
calls RequestTranslationBlockInterrupt(excludeLastInstruction: true) to abort
the translation block and roll the PC back.

Expected results:
  Upstream Renode (without the fix) : FAIL  -- stacked PC != faulting address
  Patched Renode (with the fix)     : PASS  -- stacked PC == faulting address

*** Variables ***
${FAULTER_BASE}                     0x50000000

${REPL}=  SEPARATOR=\n
...  """
...  cpu: CPU.CortexM @ sysbus
...  ${SPACE*4}cpuType: "cortex-m33"
...  ${SPACE*4}nvic: nvic
...  nvic: IRQControllers.NVIC @ sysbus new Bus.BusPointRegistration {
...  ${SPACE*8}address: 0xE000E000;
...  ${SPACE*8}cpu: cpu
...  ${SPACE*4}}
...  ${SPACE*4}-> cpu@0
...  mem: Memory.MappedMemory @ sysbus 0x0
...  ${SPACE*4}size: 0x40000
...  faulter: BusFaultGenerator @ sysbus ${FAULTER_BASE}
...  ${SPACE*4}cpu: cpu
...  ${SPACE*4}nvic: nvic
...  """

# ARM Thumb-2 assembly: triggers a bus fault via a READ from the
# BusFaultGenerator peripheral.  After the fault handler runs:
#   R10 = expected faulting instruction address (captured by ADR before fault)
#   R11 = stacked PC from exception frame (read in handler)
#
# Note: BFAR (0xE000ED38) is not read because upstream Renode's NVIC does
# not implement the BusFaultAddress register (writes are silently dropped,
# reads return 0).
${ASM_READ_FAULT}=  SEPARATOR=\n
...  """
...  Vector_Table:
...  .word 0x40000 /* initial SP (top of 256 KB memory) */
...  .word Reset_Handler+1 /* Reset vector */
...  .word 0 /* NMI */
...  .word 0 /* HardFault */
...  .word 0 /* MemManage */
...  .word BusFault_Handler+1 /* BusFault vector */
...  .align 8
...
...  Reset_Handler:
...  ldr r1, =0xE000ED24 /* SHCSR */
...  ldr r2, [r1]
...  orr r2, r2, #(1 << 17) /* BUSFAULTENA */
...  str r2, [r1]
...  ldr r0, =0x50000000 /* BusFaultGenerator address */
...  adr r10, fault_instr
...  fault_instr:
...  ldr r3, [r0] /* READ triggers bus fault */
...  mov r10, #0 /* not reached if fault is synchronous */
...  1: wfi
...  b 1b
...
...  BusFault_Handler:
...  ldr r11, [sp, #24] /* stacked PC */
...  1: wfi
...  b 1b
...  """

# Same test but the faulting access is a WRITE instead of a READ.
${ASM_WRITE_FAULT}=  SEPARATOR=\n
...  """
...  Vector_Table:
...  .word 0x40000 /* initial SP (top of 256 KB memory) */
...  .word Reset_Handler+1 /* Reset vector */
...  .word 0 /* NMI */
...  .word 0 /* HardFault */
...  .word 0 /* MemManage */
...  .word BusFault_Handler+1 /* BusFault vector */
...  .align 8
...
...  Reset_Handler:
...  ldr r1, =0xE000ED24 /* SHCSR */
...  ldr r2, [r1]
...  orr r2, r2, #(1 << 17) /* BUSFAULTENA */
...  str r2, [r1]
...  ldr r0, =0x50000000 /* BusFaultGenerator address */
...  adr r10, fault_instr
...  fault_instr:
...  str r3, [r0] /* WRITE triggers bus fault */
...  mov r10, #0 /* not reached if fault is synchronous */
...  1: wfi
...  b 1b
...
...  BusFault_Handler:
...  ldr r11, [sp, #24] /* stacked PC */
...  1: wfi
...  b 1b
...  """

*** Keywords ***
Create Machine
    Execute Command                 mach create
    Execute Command                 include @${CURDIR}/BusFaultGenerator.cs
    Execute Command                 machine LoadPlatformDescriptionFromString ${REPL}

Verify Precise Bus Fault Registers
    # R10 must NOT be zero -- that would mean the fault was delivered
    # asynchronously and the mov after the faulting instruction executed.
    ${r10}=                         Execute Command  cpu GetRegisterUnsafe 10
    Should Not Be Equal As Numbers  ${r10}  0
    ...                             msg=Fault was not taken synchronously: R10 was overwritten to 0

    # The stacked PC (R11) must equal the address of the faulting
    # instruction (R10).  This is the key assertion for a precise fault.
    ${r11}=                         Execute Command  cpu GetRegisterUnsafe 11
    Should Be Equal As Numbers      ${r10}  ${r11}
    ...                             msg=Stacked PC (R11=${r11}) does not match faulting instruction address (R10=${r10}) -- fault is imprecise

*** Test Cases ***
Read Access Should Produce Precise Bus Fault
    Create Machine
    Execute Command                 cpu AssembleBlock 0x0 ${ASM_READ_FAULT}
    Execute Command                 cpu VectorTableOffset 0x0
    Execute Command                 cpu Step 100
    Verify Precise Bus Fault Registers

Write Access Should Produce Precise Bus Fault
    Create Machine
    Execute Command                 cpu AssembleBlock 0x0 ${ASM_WRITE_FAULT}
    Execute Command                 cpu VectorTableOffset 0x0
    Execute Command                 cpu Step 100
    Verify Precise Bus Fault Registers
