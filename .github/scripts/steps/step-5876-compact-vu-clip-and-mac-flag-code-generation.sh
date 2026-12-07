python - <<'PYTHON'
from pathlib import Path

def edit(name, apply):
    p = Path(name)
    raw = p.read_bytes()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    p.write_bytes(apply(raw.decode().replace("\r\n", "\n")).encode().replace(b"\n", eol))

def replace(s, a, b):
    assert s.count(a) == 1, a
    return s.replace(a, b)

def allocator(s):
    s = replace(s, "int xyzw = 0, bool cloneWrite = true)", "int xyzw = 0, bool cloneWrite = true, bool broadcastW = false)")
    s = replace(s, "\t\t//DevCon.WriteLn(\"vfLoadReg", "\t\tpxAssert(!broadcastW || (vfLoadReg >= 0 && vfWriteReg == 0 && xyzw == 1 && cloneWrite));\n\t\t//DevCon.WriteLn(\"vfLoadReg")
    s = replace(s, "xPSHUF.D(xmmZ, xmmI, 3);", "xPSHUF.D(xmmZ, xmmI, broadcastW ? 0xff : 3);")
    s = replace(s, "mVUloadReg(xmmX, ptr[&getVF(vfLoadReg)], xyzw);", """mVUloadReg(xmmX, ptr[&getVF(vfLoadReg)], xyzw);
			if (broadcastW)
				xPSHUF.D(xmmX, xmmX, 0);""")
    return s

def upper(s):
    s = replace(s, "\txAND(mReg, AND_XYZW);", "\tif (AND_XYZW != 0xf)\n\t\txAND(mReg, AND_XYZW);")
    s = replace(s, "\txAND(gprT2, AND_XYZW); // Grab \"Is Zero\" bits from the previous calculation", "\tif (AND_XYZW != 0xf)\n\t\txAND(gprT2, AND_XYZW);")
    s = replace(s, "\t\txAND(mReg, 0xFF); // Ignore overflow bits, they're handled separately",
        "\t\tif (mFLAG.doFlag && CHECK_VUOVERFLOWHACK)\n\t\t\txAND(mReg, 0xFF); // Overflow bits are handled separately.")
    start = s.index("mVUop(mVU_CLIP)")
    end = s.index("\n// Micro VU Micromode Upper instructions", start)
    clip = s[start:end]
    clip = replace(clip, "allocReg(_Fs_, 0, 0xf)", "allocReg(_Fs_)")
    clip = replace(clip, "allocReg(_Ft_, 0, 0x1)", "allocReg(_Ft_, 0, 0x1, true, true)")
    clip = replace(clip, "\n\t\tmVUunpack_xyzw(Ft, Ft, 0);", "")
    clip = replace(clip, """		xPXOR    (Fs, t1, ptr128[mVUglob.signbit]); // Negate
		xPCMP.GTD(t1, Ft); // +w, +z, +y, +x
		xPCMP.GTD(Fs, Ft); // -w, -z, -y, -x

		xPBLEND.W (Fs, t1, 0x55); // Squish together
		xPACK.SSWB(Fs, Fs);       // Convert u16 to u8
		xPMOVMSKB (gprT2, Fs);    // Get bitmask""", """		// The denormal comparison consumed the zero temporary. Reuse it
		// for the negative lanes so the cached source remains read-only.
		xPXOR    (t2, t1, ptr128[mVUglob.signbit]);
		xPCMP.GTD(t1, Ft);
		xPCMP.GTD(t2, Ft);

		xPBLEND.W (t2, t1, 0x55);
		xPACK.SSWB(t2, t2);
		xPMOVMSKB (gprT2, t2);""")
    return s[:start] + clip + s[end:]

edit("pcsx2/x86/microVU_IR.h", allocator)
edit("pcsx2/x86/microVU_Upper.inl", upper)
PYTHON
