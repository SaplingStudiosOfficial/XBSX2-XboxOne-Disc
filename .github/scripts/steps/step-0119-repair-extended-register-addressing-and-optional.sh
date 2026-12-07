python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

mode=os.environ.get('CROW_EE_JIT','repaired')
assert mode in ('stock','repaired','compact-imm','compact-logic','memory','memory-logic','cache','cache-logic','link','link-logic','delay-link','ee-fast')
if mode!='stock':
    f='common/emitter/x86emitter.cpp'
    # A single reduced register is in Index, but REX.B (not REX.X) extends it.
    # Keep NeedsSibMagic unchanged: all REX/VEX helpers already choose B correctly.
    # Encode R12 with an explicit no-index SIB byte, and R13 with disp8=0.
    change(f, '''				if (info.Index == rbp && displacement_size == 0)
					displacement_size = 1; // forces [ebp] to be encoded as [ebp+0]!

				ModRM(displacement_size, regfield, info.Index.Id & 7);''', '''				const uint base = info.Index.Id & 7;
				if (base == ModRm_UseDisp32 && displacement_size == 0)
					displacement_size = 1; // RBP and R13 require an explicit zero displacement.

				ModRM(displacement_size, regfield, base);
				if (base == ModRm_UseSib)
					SibSB(0, Sib_EIZ, base); // R12: REX.B selects the base, no index.''')
    change(f, 'SibSB(info.Scale, info.Index.Id, Sib_UseDisp32);', 'SibSB(info.Scale, info.Index.Id & 7, Sib_UseDisp32);')
    change(f, '''				if (info.Base == rbp && displacement_size == 0)
					displacement_size = 1; // forces [ebp] to be encoded as [ebp+0]!''', '''				if ((info.Base.Id & 7) == Sib_UseDisp32 && displacement_size == 0)
					displacement_size = 1; // RBP/R13 as SIB base also need disp8=0.''')
    # Add exact-byte regressions to the upstream test suite, not just a formula test.
    test='tests/ctest/common/x86emitter/codegen_tests_main.cpp'
    change(test,'TEST(CodegenTests, LEATest)\n{','''TEST(CodegenTests, CrowExtendedAddressTest)
{
	CODEGEN_TEST(xMOV(eax, ptr32[r12]), "41 8b 04 24");
	CODEGEN_TEST(xMOV(eax, ptr32[r13]), "41 8b 45 00");
	CODEGEN_TEST(xLEA(r13d, ptr[r12+1], true), "45 8d 6c 24 01");
	CODEGEN_TEST(xMOV(eax, ptr32[r12*2+0x12345678]), "42 8b 04 65 78 56 34 12");
	CODEGEN_TEST(xMOV(eax, ptr32[r12*2+r13]), "43 8b 44 65 00");
}

TEST(CodegenTests, LEATest)
{''')
if mode=='compact-imm':
    # Deliberately limited to two existing EE immediate arithmetic paths.
    # Keep source-memory, same-register, zero-immediate, sign-extension and flags
    # handling unchanged. No original V6 binary add, shift, AND or IOP patches.
    f='pcsx2/x86/ix86-32/iR5900AritImm.cpp'
    change(f, '\trecMoveStoT(info);\n\txADD(xRegister32(EEREC_T), _Imm_);\n\txMOVSX(xRegister64(EEREC_T), xRegister32(EEREC_T));', '''	if (_Imm_ != 0 && (info & PROCESS_EE_S) && EEREC_T != EEREC_S)
		xLEA(xRegister32(EEREC_T), ptr[xAddressReg(EEREC_S) + static_cast<sptr>(_Imm_)], true);
	else
	{
		recMoveStoT(info);
		xADD(xRegister32(EEREC_T), _Imm_);
	}
	xMOVSX(xRegister64(EEREC_T), xRegister32(EEREC_T));''')
    change(f, '\trecMoveStoT64(info);\n\txADD(xRegister64(EEREC_T), _Imm_);', '''	if (_Imm_ != 0 && (info & PROCESS_EE_S) && EEREC_T != EEREC_S)
		xLEA(xRegister64(EEREC_T), ptr[xAddressReg(EEREC_S) + static_cast<sptr>(_Imm_)], true);
	else
	{
		recMoveStoT64(info);
		xADD(xRegister64(EEREC_T), _Imm_);
	}''')
if mode in ('compact-logic','memory-logic','cache-logic','link-logic','delay-link','ee-fast'):
    # No LEA changes, allocator changes, guest timing changes or BMI/AVX.
    f='pcsx2/x86/ix86-32/iR5900AritImm.cpp'
    change(f, '\t\trecMoveStoT64(info);\n\t\txOP(xRegister64(EEREC_T), _ImmU_);', '''		if (op == LogicalOp::AND)
		{
			// A zero-extended 16-bit immediate guarantees the high 32 bits are zero.
			if (_ImmU_ == 0xffff && (info & PROCESS_EE_S))
				xMOVZX(xRegister32(EEREC_T), xRegister16(EEREC_S));
			else
			{
				recMoveStoT64(info);
				xAND(xRegister32(EEREC_T), _ImmU_);
			}
		}
		else
		{
			recMoveStoT64(info);
			xOP(xRegister64(EEREC_T), _ImmU_);
		}''')
    f='pcsx2/x86/ix86-32/iR5900Shift.cpp'
    for shift in ('SHL','SHR','SAR'):
        old='\trecMoveTtoD(info);\n\tif (sa != 0)\n\t\tx'+shift+'(xRegister32(EEREC_D), sa);\n\txMOVSX(xRegister64(EEREC_D), xRegister32(EEREC_D));'
        new='\tif (sa == 0)\n\t{\n\t\tif (info & PROCESS_EE_T)\n\t\t\txMOVSX(xRegister64(EEREC_D), xRegister32(EEREC_T));\n\t\telse\n\t\t\txMOVSX(xRegister64(EEREC_D), ptr32[&cpuRegs.GPR.r[_Rt_].UL[0]]);\n\t\treturn;\n\t}\n\trecMoveTtoD(info);\n\tx'+shift+'(xRegister32(EEREC_D), sa);'
        if shift!='SHR':
            new+='\n\txMOVSX(xRegister64(EEREC_D), xRegister32(EEREC_D));'
        else:
            new+='\n\t// Nonzero logical right shift clears bit 31; the 32-bit write already zero extends.'
        change(f,old,new)
print('CrowPS2 V6.9 emitter mode:',mode)
PYTHON
git diff --check
