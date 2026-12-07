python - <<'PYTHON'
from pathlib import Path
import os, xml.etree.ElementTree as ET
mode = os.environ['CROW_COMPILER']
assert mode in ('clang-jaguar','clang-generic')
def change(path, old, new):
    p=Path(path); data=p.read_bytes(); nl=b'\r\n' if b'\r\n' in data else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert data.count(a)==1,(path,old,data.count(a))
    p.write_bytes(data.replace(a,b)); ET.parse(p)
# Keep the solution, app packaging, common emitter and dependencies in Release/x64.
# Select Clang only for the core static library. Do not pass a global PlatformToolset.
project='pcsx2/pcsx2.vcxproj'
change(project, '<PlatformToolset Condition="!$(Configuration.Contains(Clang))">$(DefaultPlatformToolset)</PlatformToolset>', '<PlatformToolset Condition="!$(Configuration.Contains(Clang))">ClangCL</PlatformToolset>')
# C++/WinRT uses throw/catch. The shared props disable compiler exception handling.
# Override only the Clang core after its imports; retain _HAS_EXCEPTIONS=0
# and the original MSVC/STL configuration across the hybrid libraries.
change(project, '<PrecompiledHeader>Use</PrecompiledHeader>', '<ExceptionHandling>Sync</ExceptionHandling>\n      <PrecompiledHeader>Use</PrecompiledHeader>')
props='common/vsprops/common.props'
if mode=='clang-jaguar':
    flags='/clang:-march=btver2'
else:
    flags='/clang:-march=nehalem /clang:-mno-avx /clang:-mno-avx2 /clang:-mno-fma /clang:-mno-bmi /clang:-mno-bmi2'
change(props, '''<AdditionalOptions Condition="'$(Platform)'=='x64' And $(Configuration.Contains(Clang)) And !$(Configuration.Contains(AVX2))"> -march=nehalem %(AdditionalOptions)</AdditionalOptions>''', '''<AdditionalOptions Condition="'$(Platform)'=='x64' And '$(PlatformToolset)'=='ClangCL' And !$(Configuration.Contains(AVX2))"> '''+flags+''' %(AdditionalOptions)</AdditionalOptions>''')
change(props, '''<AdditionalOptions Condition="!$(Configuration.Contains(Clang))">%(AdditionalOptions) /Zc:externConstexpr /Zc:__cplusplus /Zo /utf-8</AdditionalOptions>''', '''<AdditionalOptions Condition="'$(PlatformToolset)'!='ClangCL'">%(AdditionalOptions) /Zc:externConstexpr /Zc:__cplusplus /Zo /utf-8</AdditionalOptions>''')
# No LLVM bitcode or MSVC /GL objects in the hybrid build. Use native COFF objects.
release='common/vsprops/CodeGen_Release.props'
change(release, '<WholeProgramOptimization>true</WholeProgramOptimization>', '<WholeProgramOptimization>false</WholeProgramOptimization>')
change(release, '<LinkTimeCodeGeneration>UseLinkTimeCodeGeneration</LinkTimeCodeGeneration>', '<LinkTimeCodeGeneration>Default</LinkTimeCodeGeneration>')
change(release, '''And !$(Configuration.Contains(Clang))">/favor:''', '''And '$(PlatformToolset)'!='ClangCL'">/favor:''')
# Verify the actual compiler and ISA in the real core translation units, not just the preflight.
guard=Path('pcsx2/CrowJaguarBuildGuard.h')
if mode=='clang-jaguar':
    isa_guard='#if !defined(__AVX__) || !defined(__F16C__) || !defined(__BMI__) || defined(__AVX2__) || defined(__FMA__) || defined(__BMI2__)\n#error CrowPS2 Jaguar core must use Family 16h features and avoid AVX2/FMA3/BMI2\n#endif\n'
else:
    isa_guard='#if defined(__AVX__) || defined(__AVX2__) || defined(__FMA__) || defined(__BMI__) || defined(__BMI2__)\n#error CrowPS2 generic control must remain at the SSE4 baseline\n#endif\n'
guard.write_text('#pragma once\n#if !defined(__clang__) || !defined(_M_X64) || !defined(__SSE4_1__) || !defined(__SSE4_2__)\n#error CrowPS2 core requires clang-cl x64 SSE4\n#endif\n'+isa_guard+'#if defined(__cplusplus) && (!defined(__cpp_exceptions) || !defined(_CPPUNWIND))\n#error CrowPS2 Clang C++ core requires /EHsc for C++/WinRT\n#endif\n',encoding='ascii')
change(project, '<ForcedIncludeFiles>PrecompiledHeader.h;%(ForcedIncludeFiles)</ForcedIncludeFiles>', '<ForcedIncludeFiles>$(ProjectDir)CrowJaguarBuildGuard.h;PrecompiledHeader.h;%(ForcedIncludeFiles)</ForcedIncludeFiles>')
print('Hybrid core flags:',flags)
print('All other projects retain MSVC Release. LTO disabled for this experimental build.')
PYTHON
git diff --check
