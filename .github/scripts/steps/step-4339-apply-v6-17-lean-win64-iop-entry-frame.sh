python - <<'PYTHON'
from pathlib import Path
import os

path = Path('pcsx2/x86/iR3000A.cpp')
data = path.read_bytes()
nl = b'\r\n' if b'\r\n' in data else b'\n'
old = '''\t{ // Properly scope the frame prologue/epilogue'''
new = '''#if defined(_WIN32) && !defined(ENABLE_VTUNE)
\t// The IOP compiler only allocates GPRs. Native helpers preserve
\t// Win64 nonvolatile XMM registers under their own ABI.
\t// Eight pushes plus 40 bytes leave RSP 16-byte aligned at
\t// calls and retain all 32 bytes of required shadow space.
\txPUSH(rbp);
\txPUSH(rbx);
\txPUSH(r12);
\txPUSH(r13);
\txPUSH(r14);
\txPUSH(r15);
\txPUSH(rdi);
\txPUSH(rsi);
\txSUB(rsp, 40);
\tif (u8* ptr = xGetTextPtr())
\t\txLoadFarAddr(RTEXTPTR, ptr);
\txJMP((void*)iopDispatcherReg);

\tiopExitRecompiledCode = xGetPtr();
\txADD(rsp, 40);
\txPOP(rsi);
\txPOP(rdi);
\txPOP(r15);
\txPOP(r14);
\txPOP(r13);
\txPOP(r12);
\txPOP(rbx);
\txPOP(rbp);
#else
\t{ // Properly scope the frame prologue/epilogue'''
a = old.encode().replace(b'\n', nl)
b = new.encode().replace(b'\n', nl)
assert data.count(a) == 1
data = data.replace(a, b)
tail = '\t\tiopExitRecompiledCode = xGetPtr();\n\t}\n\n\txRET();'
a = tail.encode().replace(b'\n', nl)
b = tail.replace('\n\n\txRET();', '\n#endif\n\n\txRET();').encode().replace(b'\n', nl)
assert data.count(a) == 1
data = data.replace(a, b)
if os.environ['EE_CPU'] in ('full-fast', 'event-inline', 'deadline-fast', 'bundle'):
    def replace(old, new):
        global data
        a = old.encode().replace(b'\n', nl)
        b = new.encode().replace(b'\n', nl)
        assert data.count(a) == 1, old
        data = data.replace(a, b)

    replace('\txJMP((void*)iopDispatcherReg);\n\n\tiopExitRecompiledCode = xGetPtr();',
        '\txMOV(ptr32[&psxRegs.iopBreak], 0);\n'
        '\txMOV(ptr32[&psxRegs.iopCycleEE], ecx);\n'
        '\txJMP((void*)iopDispatcherReg);\n\n\tiopExitRecompiledCode = xGetPtr();\n'
        '\txMOV(eax, ptr32[&psxRegs.iopBreak]);\n'
        '\txADD(eax, ptr32[&psxRegs.iopCycleEE]);')
    replace('static __noinline s32 recExecuteBlock(s32 eeCycles)\n{',
        'static __noinline s32 recExecuteBlock(s32 eeCycles)\n{\n'
        '#if defined(_WIN32) && !defined(ENABLE_VTUNE)\n'
        '\treturn reinterpret_cast<s32 (*)(s32)>(const_cast<void*>(iopEnterRecompiledCode))(eeCycles);\n#else')
    replace('\treturn psxRegs.iopBreak + psxRegs.iopCycleEE;\n}',
        '\treturn psxRegs.iopBreak + psxRegs.iopCycleEE;\n#endif\n}')
path.write_bytes(data)
print('V6.17: omit ten XMM saves and restores per Win64 IOP slice')
PYTHON
git diff --check
