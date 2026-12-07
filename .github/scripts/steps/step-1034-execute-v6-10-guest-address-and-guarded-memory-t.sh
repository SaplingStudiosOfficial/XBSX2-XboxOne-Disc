set -euo pipefail
cat > /tmp/crow-memory-regression.cpp <<'CPP'
#include "pcsx2/x86/ix86-32/CrowEEAddress.h"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <sys/mman.h>
using namespace x86Emitter;
void pxOnAssertFail(const char* f,int l,const char* fn,const char* msg) { std::fprintf(stderr,"%s:%d %s: %s\n",f,l,fn,msg); std::abort(); }
static void prologue() { for(unsigned char b:{0x53,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}) xWrite8(b); }
static void epilogue() { for(unsigned char b:{0x41,0x5f,0x41,0x5e,0x41,0x5d,0x41,0x5c,0x5d,0x5b,0xc3}) xWrite8(b); }
int main() {
    auto* mem=static_cast<unsigned char*>(mmap(nullptr,4096,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0));
    if(mem==MAP_FAILED) return 1;
    auto writable=[&](){if(mprotect(mem,4096,PROT_READ|PROT_WRITE)) std::abort(); xSetPtr(mem);};
    auto executable=[&](){if(mprotect(mem,4096,PROT_READ|PROT_EXEC)) std::abort();};
    const int offsets[]={-32768,-129,-128,-1,1,127,128,256,32767};
    const uint64_t edges[]={0,1,0x7fffffff,0x80000000,0xffffffff,0x100000000,0x12345678ffffffffULL,0x8000000000000000ULL,~0ULL};
    uint64_t seed=0x9e3779b97f4a7c15ULL; unsigned addr_cases=0,mem_cases=0;
    using AddressFn=uint64_t(*)(uint64_t);
    for(int src=0;src<16;++src) for(int dst=0;dst<16;++dst) {
        if(src==4||dst==4) continue;
        for(int off:offsets) for(bool align:{false,true}) {
            writable(); prologue(); xMOV(xRegister64(src),rdi);
            CrowEmitEEAddress(xRegister32(dst),src,off);
            if(align) xAND(xRegister32(dst),~0x0f);
            xMOV(rax,xRegister64(dst)); epilogue(); executable();
            auto fn=reinterpret_cast<AddressFn>(mem);
            for(int j=0;j<25;++j) {
                seed^=seed<<13;seed^=seed>>7;seed^=seed<<17;
                const uint64_t v=j<9?edges[j]:seed;
                uint32_t expected=static_cast<uint32_t>(v)+static_cast<uint32_t>(off);
                if(align) expected&=~0x0fu;
                if(fn(v)!=expected) {std::fprintf(stderr,"address mismatch %d %d %d\n",src,dst,off);return 2;} ++addr_cases;
            }
        }
    }
    // Actual accesses with the reserved RBP fastmem base, and RCX as Win64 address scratch.
    // Guard pages around a writable 4KiB buffer catch out-of-range accesses.
    auto* guard=static_cast<uint8_t*>(mmap(nullptr,12288,PROT_NONE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0));
    if(guard==MAP_FAILED||mprotect(guard+4096,4096,PROT_READ|PROT_WRITE)) return 3;
    auto* data=guard+4096;
    using MemoryFn=uint64_t(*)(uint64_t,uint8_t*,uint64_t);
    for(int src=0;src<16;++src) {
        if(src==4||src==5||src==11) continue; // RSP, fastmem base, saved value
        for(int off:offsets) for(int width:{1,2,4,8,16}) {
            writable(); prologue(); xMOV(rbp,rsi); xMOV(r11,rdx); xMOV(xRegister64(src),rdi);
            CrowEmitEEAddress(ecx,src,off);
            if(width==16) xAND(ecx,~0x0f);
            if(width==1) {xMOV(ptr8[rbp+rcx],r11b); xMOVZX(eax,ptr8[rbp+rcx]);}
            if(width==2) {xMOV(ptr16[rbp+rcx],xRegister16(11)); xMOVZX(eax,ptr16[rbp+rcx]);}
            if(width==4) {xMOV(ptr32[rbp+rcx],r11d); xMOV(eax,ptr32[rbp+rcx]);}
            if(width==8) {xMOV(ptr64[rbp+rcx],r11); xMOV(rax,ptr64[rbp+rcx]);}
            if(width==16) {xMOVDZX(xmm0,r11); xMOVAPS(ptr128[rbp+rcx],xmm0); xMOVAPS(xmm1,ptr128[rbp+rcx]); xMOVD(rax,xmm1);}
            epilogue(); executable(); auto fn=reinterpret_cast<MemoryFn>(mem);
            for(uint32_t target:{0u,1u,15u,16u,127u,2047u,4080u}) {
                uint32_t base=target-static_cast<uint32_t>(off);
                const uint64_t guest=0x1234567800000000ULL|base;
                const uint64_t value=0xfedcba9876543210ULL;
                std::memset(data,0xa5,4096);
                uint64_t expected=width>=8?value:value&((1ULL<<(width*8))-1);
                uint32_t dest=width==16?target&~15u:target;
                if(fn(guest,data,value)!=expected) return 4;
                for(unsigned i=0;i<4096;++i) {
                    const uint8_t want=(i<dest||i>=dest+width)?0xa5:(i-dest<8?static_cast<uint8_t>(value>>(8*(i-dest))):0);
                    if(data[i]!=want) return 5;
                }
                ++mem_cases;
            }
        }
    }
    munmap(guard,12288); munmap(mem,4096);
    std::printf("PASS: %u native wrapped address tests and %u guarded-buffer load/store tests\n",addr_cases,mem_cases);
}
CPP
CXX=clang++
if ! command -v "$CXX" >/dev/null; then CXX=g++; fi
"$CXX" -std=c++20 -O2 -msse4.1 -mno-avx -ffunction-sections -fdata-sections -I. /tmp/crow-memory-regression.cpp /tmp/crow-x86emitter.o /tmp/crow-movs.o /tmp/crow-groups.o /tmp/crow-simd.o -Wl,--gc-sections -o /tmp/crow-memory-regression
/tmp/crow-memory-regression
