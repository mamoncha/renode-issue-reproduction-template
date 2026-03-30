//
// Standalone peripheral that generates a bus fault on any read or write
// access.  It sets CFSR (PRECISERR) and pends the BusFault exception.
//
// When CortexM.RequestTranslationBlockInterrupt is available (i.e. on a
// patched Renode), it is called via reflection to abort the current
// translation block and roll the PC back to the faulting instruction,
// producing a synchronous precise fault.  On upstream Renode where the
// method does not exist, the fault is delivered imprecisely.
//
// Note: BFAR (BusFaultAddress at NVIC offset 0xD38) is not set because
// upstream Renode's NVIC does not register it in the RegisterCollection
// -- writes are silently dropped.
//

using System.Reflection;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.IRQControllers;

namespace Antmicro.Renode.Peripherals
{
    public class BusFaultGenerator : IDoubleWordPeripheral, IWordPeripheral, IBytePeripheral, IKnownSize
    {
        public BusFaultGenerator(Machine machine, CortexM cpu, NVIC nvic)
        {
            this.cpu = cpu;
            this.nvic = nvic;

            tbInterruptMethod = typeof(CortexM).GetMethod(
                "RequestTranslationBlockInterrupt",
                BindingFlags.Public | BindingFlags.Instance,
                null,
                new[] { typeof(bool) },
                null
            );
        }

        public uint ReadDoubleWord(long offset) { TriggerBusFault(offset); return 0; }
        public void WriteDoubleWord(long offset, uint value) { TriggerBusFault(offset); }
        public ushort ReadWord(long offset) { TriggerBusFault(offset); return 0; }
        public void WriteWord(long offset, ushort value) { TriggerBusFault(offset); }
        public byte ReadByte(long offset) { TriggerBusFault(offset); return 0; }
        public void WriteByte(long offset, byte value) { TriggerBusFault(offset); }
        public void Reset() { }
        public long Size => 0x1000;

        private void TriggerBusFault(long offset)
        {
            uint cfsr = cpu.FaultStatus;
            cfsr = (cfsr & 0xFFFF00FFu)
                | (1u << 9);   // PRECISERR
            cpu.FaultStatus = cfsr;

            nvic.SetPendingIRQ(5);

            // If the patched CortexM exposes RequestTranslationBlockInterrupt,
            // call it so the stacked PC points at the faulting instruction.
            tbInterruptMethod?.Invoke(cpu, new object[] { true });
        }

        private readonly CortexM cpu;
        private readonly NVIC nvic;
        private readonly MethodInfo tbInterruptMethod;
    }
}
