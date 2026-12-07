set -euo pipefail
cat > /tmp/crow-emitter-regression.cpp <<'CPP'
#include "common/emitter/x86emitter.h"
#include <array>
#include <bit>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <sys/mman.h>
using namespace x86Emitter;
void pxOnAssertFail(const char* f,int l,const char* fn,const char* msg) { std::fprintf(stderr,"%s:%d %s: %s\n",f,l,fn,msg); std::abort(); }
static unsigned byte_cases=0, exec_cases=0;
static void expect(const unsigned char* buf, std::initializer_list<unsigned char> bytes) {
    if (static_cast<size_t>(xGetPtr()-buf)!=bytes.size() || std::memcmp(buf,bytes.begin(),bytes.size())) {
        std::fprintf(stderr,"Unexpected emitted bytes: "); for(auto p=buf;p<xGetPtr();++p) std::fprintf(stderr,"%02x ",*p); std::abort();
    }
    ++byte_cases;
}
int main() {
    unsigned char buf[128];
    xSetPtr(buf); xMOV(eax,ptr32[r12]); expect(buf,{0x41,0x8b,0x04,0x24});
    xSetPtr(buf); xMOV(eax,ptr32[r13]); expect(buf,{0x41,0x8b,0x45,0});
    xSetPtr(buf); xLEA(r13d,ptr[r12+1],true); xMOVSX(r13,r13d); expect(buf,{0x45,0x8d,0x6c,0x24,1,0x4d,0x63,0xed});
    xSetPtr(buf); xMOV(eax,ptr32[r12*2+0x12345678]); expect(buf,{0x42,0x8b,0x04,0x65,0x78,0x56,0x34,0x12});
    xSetPtr(buf); xMOV(eax,ptr32[r12*2+r13]); expect(buf,{0x43,0x8b,0x44,0x65,0});
    xSetPtr(buf); xMOV(eax,ptr32[rsp]); expect(buf,{0x8b,0x04,0x24});
    xSetPtr(buf); xMOV(eax,ptr32[rbp]); expect(buf,{0x8b,0x45,0});
    // Real generated instructions, executed on x86-64 Linux. Save all SysV
    // nonvolatile registers, never allocate RSP, and return through RAX.
    auto* mem=static_cast<unsigned char*>(mmap(nullptr,4096,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0));
    if(mem==MAP_FAILED) return 2;
    using Fn=uint64_t(*)(uint64_t);
    const std::array<int,9> disps{-32768,-129,-128,-1,1,127,128,256,32767};
    const std::array<uint64_t,9> edges{0,1,0x7fffffff,0x80000000,0xffffffff,0x100000000,0x7fffffffffffffffULL,0x8000000000000000ULL,~0ULL};
    uint64_t seed=0x123456789abcdefULL;
    for(int s=0;s<16;++s) for(int d=0;d<16;++d) {
        if(s==4||d==4||s==d) continue;
        for(int disp:disps) for(bool wide:{false,true}) {
            if(mprotect(mem,4096,PROT_READ|PROT_WRITE)) return 3;
            xSetPtr(mem);
            // push rbx, rbp, r12-r15; raw bytes for harness only.
            for(unsigned char b: {0x53,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}) xWrite8(b);
            xMOV(xRegister64(s),rdi);
            if(wide) xLEA(xRegister64(d),ptr[xAddressReg(s)+static_cast<sptr>(disp)],true);
            else {xLEA(xRegister32(d),ptr[xAddressReg(s)+static_cast<sptr>(disp)],true); xMOVSX(xRegister64(d),xRegister32(d));}
            xMOV(rax,xRegister64(d));
            for(unsigned char b: {0x41,0x5f,0x41,0x5e,0x41,0x5d,0x41,0x5c,0x5d,0x5b,0xc3}) xWrite8(b);
            if(mprotect(mem,4096,PROT_READ|PROT_EXEC)) return 4;
            auto fn=reinterpret_cast<Fn>(mem);
            for(int j=0;j<25;++j) {
                seed^=seed<<13; seed^=seed>>7; seed^=seed<<17;
                uint64_t val=j<static_cast<int>(edges.size())?edges[j]:seed;
                uint64_t sum=val+static_cast<uint64_t>(static_cast<int64_t>(disp));
                uint64_t expected=wide?sum:static_cast<uint64_t>(static_cast<int64_t>(std::bit_cast<int32_t>(static_cast<uint32_t>(sum))));
                if(fn(val)!=expected) {std::fprintf(stderr,"execution mismatch s=%d d=%d disp=%d wide=%d\n",s,d,disp,wide); return 5;}
                ++exec_cases;
            }
        }
    }
    // V6.9: execute each new logical sequence, including source/destination aliasing.
    unsigned logical_cases=0;
    using MemFn=uint64_t(*)(const uint64_t*);
    for(int src=0;src<16;++src) for(int dst=0;dst<16;++dst) {
        if(src==4||dst==4) continue;
        for(int op=0;op<5;++op) for(int arg=0;arg<(op==2?31:op==0?5:1);++arg) {
            if(mprotect(mem,4096,PROT_READ|PROT_WRITE)) return 6;
            xSetPtr(mem);
            for(unsigned char b: {0x53,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}) xWrite8(b);
            const uint32_t masks[]={1,0x7f,0x8000,0xfffe,0xffff};
            if(op==4) xMOVSX(xRegister64(dst),ptr32[rdi]);
            else {
                xMOV(xRegister64(src),rdi);
                if(op==0) {xMOV(xRegister64(dst),xRegister64(src)); xAND(xRegister32(dst),masks[arg]);}
                if(op==1) xMOVZX(xRegister32(dst),xRegister16(src));
                if(op==2) {xMOV(xRegister32(dst),xRegister32(src)); xSHR(xRegister32(dst),arg+1);}
                if(op==3) xMOVSX(xRegister64(dst),xRegister32(src));
            }
            xMOV(rax,xRegister64(dst));
            for(unsigned char b: {0x41,0x5f,0x41,0x5e,0x41,0x5d,0x41,0x5c,0x5d,0x5b,0xc3}) xWrite8(b);
            if(mprotect(mem,4096,PROT_READ|PROT_EXEC)) return 7;
            for(int j=0;j<25;++j) {
                seed^=seed<<13; seed^=seed>>7; seed^=seed<<17;
                uint64_t val=j<static_cast<int>(edges.size())?edges[j]:seed;
                uint64_t expected=op==0?(val&masks[arg]):op==1?(val&0xffff):op==2?(static_cast<uint32_t>(val)>>(arg+1)):static_cast<uint64_t>(static_cast<int64_t>(std::bit_cast<int32_t>(static_cast<uint32_t>(val))));
                uint64_t actual=op==4?reinterpret_cast<MemFn>(mem)(&val):reinterpret_cast<Fn>(mem)(val);
                if(actual!=expected) {std::fprintf(stderr,"V6.9 mismatch src=%d dst=%d op=%d arg=%d\n",src,dst,op,arg); return 8;}
                ++logical_cases;
            }
        }
    }
    std::printf("PASS: %u logical and shift native executions\n",logical_cases);
    munmap(mem,4096);
    std::printf("PASS: %u exact-byte checks and %u native arithmetic executions\n",byte_cases,exec_cases);
}
CPP
CXX=clang++
if ! command -v "$CXX" >/dev/null; then CXX=g++; fi
"$CXX" --version
flags=(-std=c++20 -O2 -msse4.1 -mno-avx -ffunction-sections -fdata-sections -I.)
for f in x86emitter movs groups simd; do
  "$CXX" "${flags[@]}" -c "common/emitter/$f.cpp" -o "/tmp/crow-$f.o"
done
"$CXX" "${flags[@]}" /tmp/crow-emitter-regression.cpp /tmp/crow-x86emitter.o /tmp/crow-movs.o /tmp/crow-groups.o /tmp/crow-simd.o -Wl,--gc-sections -o /tmp/crow-emitter-regression
/tmp/crow-emitter-regression
