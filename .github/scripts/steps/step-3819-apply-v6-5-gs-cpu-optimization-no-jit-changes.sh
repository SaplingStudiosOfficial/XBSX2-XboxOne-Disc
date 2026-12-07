python - <<'PYTHON'
from pathlib import Path
import os

def change(file, old, new):
    p=Path(file); d=p.read_bytes(); nl=b'\r\n' if b'\r\n' in d else b'\n'
    a=old.encode().replace(b'\n',nl); b=new.encode().replace(b'\n',nl)
    assert d.count(a)==1,(file,old[:100],d.count(a))
    p.write_bytes(d.replace(a,b))

mode=os.environ.get('CROW_GS_CPU','packed')
assert mode in ('stock','packed')
if mode=='packed':
    f='pcsx2/GS/Renderers/Common/GSVertexTraceFMM.cpp'
    change(f, '''\tGSVector4 tmax = s_minmax.yyyy();
\tGSVector4i tnan''', '''\tGSVector4 tmax = s_minmax.yyyy();
\t// UV coordinates are unsigned 16-bit values. Reduce in packed integer lanes
\t// and widen only once per draw; floating ST/Q and NaN handling stay unchanged.
\tGSVector4i uvmin = GSVector4i::xffffffff();
\tGSVector4i uvmax = GSVector4i::zero();
\tGSVector4i tnan''')
    change(f,'[&tmin, &tmax, &cmin, &cmax, &pmin, &pmax, &tnan]', '[&tmin, &tmax, &uvmin, &uvmax, &cmin, &cmax, &pmin, &pmax, &tnan]')
    change(f,'''\t\tif (tme)
\t\t{
\t\t\tif (!fst)''','''\t\tconst GSVector4i xyzf0(v0.m[1]);
\t\tconst GSVector4i xyzf1(v1.m[1]);
\t\tif (tme)
\t\t{
\t\t\tif (!fst)''')
    change(f,'''\t\t\t\tGSVector4i uv0(v0.m[1]);
\t\t\t\tGSVector4i uv1(v1.m[1]);

\t\t\t\tGSVector4 st0 = GSVector4(uv0.uph16()).xyxy();
\t\t\t\tGSVector4 st1 = GSVector4(uv1.uph16()).xyxy();

\t\t\t\ttmin = tmin.min(st0.min(st1));
\t\t\t\ttmax = tmax.max(st0.max(st1));''','''\t\t\t\tuvmin = uvmin.min_u16(xyzf0.min_u16(xyzf1));
\t\t\t\tuvmax = uvmax.max_u16(xyzf0.max_u16(xyzf1));''')
    change(f,'''\t\tGSVector4i xyzf0(v0.m[1]);
\t\tGSVector4i xyzf1(v1.m[1]);

\t\tGSVector4i xy0''','''\t\tGSVector4i xy0''')
    change(f,'''\t\tif (fst)
\t\t{
\t\t\ts = GSVector4(1.0f / 16, 1.0f).xxyy();''','''\t\tif (fst)
\t\t{
\t\t\t// The upper half contains U,V,FOG; xyxy selects only U,V.
\t\t\t// All u16 values are exactly representable as float.
\t\t\ttmin = GSVector4(uvmin.uph16()).xyxy();
\t\t\ttmax = GSVector4(uvmax.uph16()).xyxy();
\t\t\ts = GSVector4(1.0f / 16, 1.0f).xxyy();''')
    # These are vector elements with no destructor side effects. Update the last
    # record in place; keep all its original fields and ordering.
    f='pcsx2/GS/GSState.cpp'
    for indent in ('\t\t\t','\t\t'):
        old='\n'.join(indent+x for x in ('GSUploadQueue transfer = m_draw_transfers.back();','m_draw_transfers.pop_back();','transfer.rect = transfer.rect.runion(r);','transfer.draw = s_n;','m_draw_transfers.push_back(transfer);'))
        new='\n'.join(indent+x for x in ('GSUploadQueue& transfer = m_draw_transfers.back();','transfer.rect = transfer.rect.runion(r);','transfer.draw = s_n;'))
        change(f,old,new)
print('CrowPS2 V6.5 GS CPU mode:',mode)
PYTHON
git diff --check
