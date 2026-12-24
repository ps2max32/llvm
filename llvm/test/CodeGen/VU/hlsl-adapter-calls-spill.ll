; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -vu-spill-qw=44 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 -verify-machineinstrs | FileCheck %s
; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -vu-spill-qw=43 -S < %s | not llc -mtriple=vu -mcpu=vu1 -O3 -o /dev/null 2>&1 | FileCheck %s --check-prefix=ERR

; Spills in a function (30 quadwords, 994-1023) and in the program that calls
; it (14, 980-993): those of the program are under the function's.
; clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2
; -finclude-default-header -discard-value-names of (vu.hlsli's functions):
;   #include "vu.hlsli"
;   VU_MEMORY(mem);
;   __attribute__((noinline)) float4 wide(uint at) {
;       float4 s[40]; float4 r = 0;
;       [unroll] for (uint i = 0; i < 40; ++i) s[i] = mem[at + i];
;       [unroll] for (uint j = 0; j < 40; ++j) r += s[j] * s[(j * 7 + 3) % 40];
;       [unroll] for (uint k = 0; k < 40; ++k) mem[at + 400 + k] = s[k] * r + s[39 - k];
;       return r;
;   }
;   [shader("compute")] [numthreads(1,1,1)] void main() {
;       float4 s[14];
;       [unroll] for (uint i = 0; i < 14; ++i) s[i] = mem[30 + i];
;       float4 r = wide(50);
;       [unroll] for (uint j = 0; j < 14; ++j) mem[512 + j] = s[j] * r + s[13 - j];
;   }

; CHECK-LABEL: _Z4widej:
; CHECK-NOT:   {{ (9[0-8][0-9]|99[0-3])[(]vi0[)]}}
; CHECK:       sq.xyzw vf{{[0-9]+}}, 1023(vi0)
; CHECK-NOT:   {{ (9[0-8][0-9]|99[0-3])[(]vi0[)]}}
; CHECK-LABEL: main:
; CHECK-NOT:   {{ (99[4-9]|10[0-9][0-9])[(]vi0[)]}}
; CHECK:       sq.xyzw vf1, 981(vi0)
; CHECK-NEXT:  nop lq.xyzw vf1, 30(vi0)
; CHECK-NEXT:  nop bal vi15, _Z4widej
; The delay slot saves a register before the function gives its result in it.
; CHECK-NEXT:  nop sq.xyzw vf1, 980(vi0)
; CHECK-NOT:   {{ (99[4-9]|10[0-9][0-9])[(]vi0[)]}}
; CHECK:       nop[e] nop

; ERR: error: {{.*}} in function main {{.*}}: VU: the spills need 44 quadwords at the top of data memory, more than the 43 reserved

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

@_ZL3mem.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str = private unnamed_addr constant [4 x i8] c"mem\00", align 1
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_spill.hlsl, ptr null }]

; Function Attrs: convergent nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.entry() #0

; Function Attrs: convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, inaccessiblemem: none, target_mem: none)
define internal spir_func noundef nofpclass(nan inf) <4 x float> @_Z4widej(i32 noundef %0) local_unnamed_addr #1 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !6
  %4 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %0) [ "convergencectrl"(token %2) ]
  %5 = add i32 %0, 1
  %6 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %5) [ "convergencectrl"(token %2) ]
  %7 = add i32 %0, 2
  %8 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %7) [ "convergencectrl"(token %2) ]
  %9 = add i32 %0, 3
  %10 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %9) [ "convergencectrl"(token %2) ]
  %11 = add i32 %0, 4
  %12 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %11) [ "convergencectrl"(token %2) ]
  %13 = add i32 %0, 5
  %14 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %13) [ "convergencectrl"(token %2) ]
  %15 = add i32 %0, 6
  %16 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %15) [ "convergencectrl"(token %2) ]
  %17 = add i32 %0, 7
  %18 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %17) [ "convergencectrl"(token %2) ]
  %19 = add i32 %0, 8
  %20 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %19) [ "convergencectrl"(token %2) ]
  %21 = add i32 %0, 9
  %22 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %21) [ "convergencectrl"(token %2) ]
  %23 = add i32 %0, 10
  %24 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %23) [ "convergencectrl"(token %2) ]
  %25 = add i32 %0, 11
  %26 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %25) [ "convergencectrl"(token %2) ]
  %27 = add i32 %0, 12
  %28 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %27) [ "convergencectrl"(token %2) ]
  %29 = add i32 %0, 13
  %30 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %29) [ "convergencectrl"(token %2) ]
  %31 = add i32 %0, 14
  %32 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %31) [ "convergencectrl"(token %2) ]
  %33 = add i32 %0, 15
  %34 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %33) [ "convergencectrl"(token %2) ]
  %35 = add i32 %0, 16
  %36 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %35) [ "convergencectrl"(token %2) ]
  %37 = add i32 %0, 17
  %38 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %37) [ "convergencectrl"(token %2) ]
  %39 = add i32 %0, 18
  %40 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %39) [ "convergencectrl"(token %2) ]
  %41 = add i32 %0, 19
  %42 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %41) [ "convergencectrl"(token %2) ]
  %43 = add i32 %0, 20
  %44 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %43) [ "convergencectrl"(token %2) ]
  %45 = add i32 %0, 21
  %46 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %45) [ "convergencectrl"(token %2) ]
  %47 = add i32 %0, 22
  %48 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %47) [ "convergencectrl"(token %2) ]
  %49 = add i32 %0, 23
  %50 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %49) [ "convergencectrl"(token %2) ]
  %51 = add i32 %0, 24
  %52 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %51) [ "convergencectrl"(token %2) ]
  %53 = add i32 %0, 25
  %54 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %53) [ "convergencectrl"(token %2) ]
  %55 = add i32 %0, 26
  %56 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %55) [ "convergencectrl"(token %2) ]
  %57 = add i32 %0, 27
  %58 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %57) [ "convergencectrl"(token %2) ]
  %59 = add i32 %0, 28
  %60 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %59) [ "convergencectrl"(token %2) ]
  %61 = add i32 %0, 29
  %62 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %61) [ "convergencectrl"(token %2) ]
  %63 = add i32 %0, 30
  %64 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %63) [ "convergencectrl"(token %2) ]
  %65 = add i32 %0, 31
  %66 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %65) [ "convergencectrl"(token %2) ]
  %67 = add i32 %0, 32
  %68 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %67) [ "convergencectrl"(token %2) ]
  %69 = add i32 %0, 33
  %70 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %69) [ "convergencectrl"(token %2) ]
  %71 = add i32 %0, 34
  %72 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %71) [ "convergencectrl"(token %2) ]
  %73 = add i32 %0, 35
  %74 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %73) [ "convergencectrl"(token %2) ]
  %75 = add i32 %0, 36
  %76 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %75) [ "convergencectrl"(token %2) ]
  %77 = add i32 %0, 37
  %78 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %77) [ "convergencectrl"(token %2) ]
  %79 = add i32 %0, 38
  %80 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %79) [ "convergencectrl"(token %2) ]
  %81 = add i32 %0, 39
  %82 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %81) [ "convergencectrl"(token %2) ]
  %83 = load <4 x float>, ptr addrspace(11) %82, align 4, !tbaa !8
  %84 = load <4 x float>, ptr addrspace(11) %80, align 4, !tbaa !8
  %85 = load <4 x float>, ptr addrspace(11) %78, align 4, !tbaa !8
  %86 = load <4 x float>, ptr addrspace(11) %76, align 4, !tbaa !8
  %87 = load <4 x float>, ptr addrspace(11) %74, align 4, !tbaa !8
  %88 = load <4 x float>, ptr addrspace(11) %72, align 4, !tbaa !8
  %89 = load <4 x float>, ptr addrspace(11) %70, align 4, !tbaa !8
  %90 = load <4 x float>, ptr addrspace(11) %68, align 4, !tbaa !8
  %91 = load <4 x float>, ptr addrspace(11) %66, align 4, !tbaa !8
  %92 = load <4 x float>, ptr addrspace(11) %64, align 4, !tbaa !8
  %93 = load <4 x float>, ptr addrspace(11) %62, align 4, !tbaa !8
  %94 = load <4 x float>, ptr addrspace(11) %60, align 4, !tbaa !8
  %95 = load <4 x float>, ptr addrspace(11) %58, align 4, !tbaa !8
  %96 = load <4 x float>, ptr addrspace(11) %56, align 4, !tbaa !8
  %97 = load <4 x float>, ptr addrspace(11) %54, align 4, !tbaa !8
  %98 = load <4 x float>, ptr addrspace(11) %52, align 4, !tbaa !8
  %99 = load <4 x float>, ptr addrspace(11) %50, align 4, !tbaa !8
  %100 = load <4 x float>, ptr addrspace(11) %48, align 4, !tbaa !8
  %101 = load <4 x float>, ptr addrspace(11) %46, align 4, !tbaa !8
  %102 = load <4 x float>, ptr addrspace(11) %44, align 4, !tbaa !8
  %103 = load <4 x float>, ptr addrspace(11) %42, align 4, !tbaa !8
  %104 = load <4 x float>, ptr addrspace(11) %40, align 4, !tbaa !8
  %105 = load <4 x float>, ptr addrspace(11) %38, align 4, !tbaa !8
  %106 = load <4 x float>, ptr addrspace(11) %36, align 4, !tbaa !8
  %107 = load <4 x float>, ptr addrspace(11) %34, align 4, !tbaa !8
  %108 = load <4 x float>, ptr addrspace(11) %32, align 4, !tbaa !8
  %109 = load <4 x float>, ptr addrspace(11) %30, align 4, !tbaa !8
  %110 = load <4 x float>, ptr addrspace(11) %28, align 4, !tbaa !8
  %111 = load <4 x float>, ptr addrspace(11) %26, align 4, !tbaa !8
  %112 = load <4 x float>, ptr addrspace(11) %24, align 4, !tbaa !8
  %113 = load <4 x float>, ptr addrspace(11) %22, align 4, !tbaa !8
  %114 = load <4 x float>, ptr addrspace(11) %20, align 4, !tbaa !8
  %115 = load <4 x float>, ptr addrspace(11) %18, align 4, !tbaa !8
  %116 = load <4 x float>, ptr addrspace(11) %16, align 4, !tbaa !8
  %117 = load <4 x float>, ptr addrspace(11) %14, align 4, !tbaa !8
  %118 = load <4 x float>, ptr addrspace(11) %12, align 4, !tbaa !8
  %119 = load <4 x float>, ptr addrspace(11) %10, align 4, !tbaa !8
  %120 = load <4 x float>, ptr addrspace(11) %8, align 4, !tbaa !8
  %121 = load <4 x float>, ptr addrspace(11) %6, align 4, !tbaa !8
  %122 = load <4 x float>, ptr addrspace(11) %4, align 4, !tbaa !8
  %123 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %119, %122
  %124 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %112, %121
  %125 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %124, %123
  %126 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %105, %120
  %127 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %126, %125
  %128 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %98, %119
  %129 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %128, %127
  %130 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %91, %118
  %131 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %130, %129
  %132 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %84, %117
  %133 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %132, %131
  %134 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %117, %116
  %135 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %134, %133
  %136 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %110, %115
  %137 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %136, %135
  %138 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %103, %114
  %139 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %138, %137
  %140 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %96, %113
  %141 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %140, %139
  %142 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %89, %112
  %143 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %142, %141
  %144 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %122, %111
  %145 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %144, %143
  %146 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %136, %145
  %147 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %108, %109
  %148 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %147, %146
  %149 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %101, %108
  %150 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %149, %148
  %151 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %94, %107
  %152 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %151, %150
  %153 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %87, %106
  %154 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %153, %152
  %155 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %126, %154
  %156 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %113, %104
  %157 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %156, %155
  %158 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %106, %103
  %159 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %158, %157
  %160 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %99, %102
  %161 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %160, %159
  %162 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %92, %101
  %163 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %162, %161
  %164 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %85, %100
  %165 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %164, %163
  %166 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %118, %99
  %167 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %166, %165
  %168 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %111, %98
  %169 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %168, %167
  %170 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %104, %97
  %171 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %170, %169
  %172 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %97, %96
  %173 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %172, %171
  %174 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %90, %95
  %175 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %174, %173
  %176 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %83, %94
  %177 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %176, %175
  %178 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %116, %93
  %179 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %178, %177
  %180 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %109, %92
  %181 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %180, %179
  %182 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %102, %91
  %183 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %182, %181
  %184 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %174, %183
  %185 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %88, %89
  %186 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %185, %184
  %187 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %121, %88
  %188 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %187, %186
  %189 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %114, %87
  %190 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %189, %188
  %191 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %107, %86
  %192 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %191, %190
  %193 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %164, %192
  %194 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %93, %84
  %195 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %194, %193
  %196 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %86, %83
  %197 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %196, %195
  %198 = add i32 %0, 400
  %199 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !6
  %200 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %122, %197
  %201 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %200, %83
  %202 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %198) [ "convergencectrl"(token %2) ]
  store <4 x float> %201, ptr addrspace(11) %202, align 4, !tbaa !8
  %203 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %121, %197
  %204 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %203, %84
  %205 = add i32 %0, 401
  %206 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %205) [ "convergencectrl"(token %2) ]
  store <4 x float> %204, ptr addrspace(11) %206, align 4, !tbaa !8
  %207 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %120, %197
  %208 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %207, %85
  %209 = add i32 %0, 402
  %210 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %209) [ "convergencectrl"(token %2) ]
  store <4 x float> %208, ptr addrspace(11) %210, align 4, !tbaa !8
  %211 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %119, %197
  %212 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %211, %86
  %213 = add i32 %0, 403
  %214 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %213) [ "convergencectrl"(token %2) ]
  store <4 x float> %212, ptr addrspace(11) %214, align 4, !tbaa !8
  %215 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %118, %197
  %216 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %215, %87
  %217 = add i32 %0, 404
  %218 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %217) [ "convergencectrl"(token %2) ]
  store <4 x float> %216, ptr addrspace(11) %218, align 4, !tbaa !8
  %219 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %117, %197
  %220 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %219, %88
  %221 = add i32 %0, 405
  %222 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %221) [ "convergencectrl"(token %2) ]
  store <4 x float> %220, ptr addrspace(11) %222, align 4, !tbaa !8
  %223 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %116, %197
  %224 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %223, %89
  %225 = add i32 %0, 406
  %226 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %225) [ "convergencectrl"(token %2) ]
  store <4 x float> %224, ptr addrspace(11) %226, align 4, !tbaa !8
  %227 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %115, %197
  %228 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %227, %90
  %229 = add i32 %0, 407
  %230 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %229) [ "convergencectrl"(token %2) ]
  store <4 x float> %228, ptr addrspace(11) %230, align 4, !tbaa !8
  %231 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %114, %197
  %232 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %231, %91
  %233 = add i32 %0, 408
  %234 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %233) [ "convergencectrl"(token %2) ]
  store <4 x float> %232, ptr addrspace(11) %234, align 4, !tbaa !8
  %235 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %113, %197
  %236 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %235, %92
  %237 = add i32 %0, 409
  %238 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %237) [ "convergencectrl"(token %2) ]
  store <4 x float> %236, ptr addrspace(11) %238, align 4, !tbaa !8
  %239 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %112, %197
  %240 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %239, %93
  %241 = add i32 %0, 410
  %242 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %241) [ "convergencectrl"(token %2) ]
  store <4 x float> %240, ptr addrspace(11) %242, align 4, !tbaa !8
  %243 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %111, %197
  %244 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %243, %94
  %245 = add i32 %0, 411
  %246 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %245) [ "convergencectrl"(token %2) ]
  store <4 x float> %244, ptr addrspace(11) %246, align 4, !tbaa !8
  %247 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %110, %197
  %248 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %247, %95
  %249 = add i32 %0, 412
  %250 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %249) [ "convergencectrl"(token %2) ]
  store <4 x float> %248, ptr addrspace(11) %250, align 4, !tbaa !8
  %251 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %109, %197
  %252 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %251, %96
  %253 = add i32 %0, 413
  %254 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %253) [ "convergencectrl"(token %2) ]
  store <4 x float> %252, ptr addrspace(11) %254, align 4, !tbaa !8
  %255 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %108, %197
  %256 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %255, %97
  %257 = add i32 %0, 414
  %258 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %257) [ "convergencectrl"(token %2) ]
  store <4 x float> %256, ptr addrspace(11) %258, align 4, !tbaa !8
  %259 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %107, %197
  %260 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %259, %98
  %261 = add i32 %0, 415
  %262 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %261) [ "convergencectrl"(token %2) ]
  store <4 x float> %260, ptr addrspace(11) %262, align 4, !tbaa !8
  %263 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %106, %197
  %264 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %263, %99
  %265 = add i32 %0, 416
  %266 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %265) [ "convergencectrl"(token %2) ]
  store <4 x float> %264, ptr addrspace(11) %266, align 4, !tbaa !8
  %267 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %105, %197
  %268 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %267, %100
  %269 = add i32 %0, 417
  %270 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %269) [ "convergencectrl"(token %2) ]
  store <4 x float> %268, ptr addrspace(11) %270, align 4, !tbaa !8
  %271 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %104, %197
  %272 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %271, %101
  %273 = add i32 %0, 418
  %274 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %273) [ "convergencectrl"(token %2) ]
  store <4 x float> %272, ptr addrspace(11) %274, align 4, !tbaa !8
  %275 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %103, %197
  %276 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %275, %102
  %277 = add i32 %0, 419
  %278 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %277) [ "convergencectrl"(token %2) ]
  store <4 x float> %276, ptr addrspace(11) %278, align 4, !tbaa !8
  %279 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %102, %197
  %280 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %279, %103
  %281 = add i32 %0, 420
  %282 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %281) [ "convergencectrl"(token %2) ]
  store <4 x float> %280, ptr addrspace(11) %282, align 4, !tbaa !8
  %283 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %101, %197
  %284 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %283, %104
  %285 = add i32 %0, 421
  %286 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %285) [ "convergencectrl"(token %2) ]
  store <4 x float> %284, ptr addrspace(11) %286, align 4, !tbaa !8
  %287 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %100, %197
  %288 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %287, %105
  %289 = add i32 %0, 422
  %290 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %289) [ "convergencectrl"(token %2) ]
  store <4 x float> %288, ptr addrspace(11) %290, align 4, !tbaa !8
  %291 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %99, %197
  %292 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %291, %106
  %293 = add i32 %0, 423
  %294 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %293) [ "convergencectrl"(token %2) ]
  store <4 x float> %292, ptr addrspace(11) %294, align 4, !tbaa !8
  %295 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %98, %197
  %296 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %295, %107
  %297 = add i32 %0, 424
  %298 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %297) [ "convergencectrl"(token %2) ]
  store <4 x float> %296, ptr addrspace(11) %298, align 4, !tbaa !8
  %299 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %97, %197
  %300 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %299, %108
  %301 = add i32 %0, 425
  %302 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %301) [ "convergencectrl"(token %2) ]
  store <4 x float> %300, ptr addrspace(11) %302, align 4, !tbaa !8
  %303 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %96, %197
  %304 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %303, %109
  %305 = add i32 %0, 426
  %306 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %305) [ "convergencectrl"(token %2) ]
  store <4 x float> %304, ptr addrspace(11) %306, align 4, !tbaa !8
  %307 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %95, %197
  %308 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %307, %110
  %309 = add i32 %0, 427
  %310 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %309) [ "convergencectrl"(token %2) ]
  store <4 x float> %308, ptr addrspace(11) %310, align 4, !tbaa !8
  %311 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %94, %197
  %312 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %311, %111
  %313 = add i32 %0, 428
  %314 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %313) [ "convergencectrl"(token %2) ]
  store <4 x float> %312, ptr addrspace(11) %314, align 4, !tbaa !8
  %315 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %93, %197
  %316 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %315, %112
  %317 = add i32 %0, 429
  %318 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %317) [ "convergencectrl"(token %2) ]
  store <4 x float> %316, ptr addrspace(11) %318, align 4, !tbaa !8
  %319 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %92, %197
  %320 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %319, %113
  %321 = add i32 %0, 430
  %322 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %321) [ "convergencectrl"(token %2) ]
  store <4 x float> %320, ptr addrspace(11) %322, align 4, !tbaa !8
  %323 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %91, %197
  %324 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %323, %114
  %325 = add i32 %0, 431
  %326 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %325) [ "convergencectrl"(token %2) ]
  store <4 x float> %324, ptr addrspace(11) %326, align 4, !tbaa !8
  %327 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %90, %197
  %328 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %327, %115
  %329 = add i32 %0, 432
  %330 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %329) [ "convergencectrl"(token %2) ]
  store <4 x float> %328, ptr addrspace(11) %330, align 4, !tbaa !8
  %331 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %89, %197
  %332 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %331, %116
  %333 = add i32 %0, 433
  %334 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %333) [ "convergencectrl"(token %2) ]
  store <4 x float> %332, ptr addrspace(11) %334, align 4, !tbaa !8
  %335 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %88, %197
  %336 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %335, %117
  %337 = add i32 %0, 434
  %338 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %337) [ "convergencectrl"(token %2) ]
  store <4 x float> %336, ptr addrspace(11) %338, align 4, !tbaa !8
  %339 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %87, %197
  %340 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %339, %118
  %341 = add i32 %0, 435
  %342 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %341) [ "convergencectrl"(token %2) ]
  store <4 x float> %340, ptr addrspace(11) %342, align 4, !tbaa !8
  %343 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %86, %197
  %344 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %343, %119
  %345 = add i32 %0, 436
  %346 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %345) [ "convergencectrl"(token %2) ]
  store <4 x float> %344, ptr addrspace(11) %346, align 4, !tbaa !8
  %347 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %85, %197
  %348 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %347, %120
  %349 = add i32 %0, 437
  %350 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %349) [ "convergencectrl"(token %2) ]
  store <4 x float> %348, ptr addrspace(11) %350, align 4, !tbaa !8
  %351 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %84, %197
  %352 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %351, %121
  %353 = add i32 %0, 438
  %354 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %353) [ "convergencectrl"(token %2) ]
  store <4 x float> %352, ptr addrspace(11) %354, align 4, !tbaa !8
  %355 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %83, %197
  %356 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %355, %122
  %357 = add i32 %0, 439
  %358 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %199, i32 %357) [ "convergencectrl"(token %2) ]
  store <4 x float> %356, ptr addrspace(11) %358, align 4, !tbaa !8
  ret <4 x float> %197
}

; Function Attrs: convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, inaccessiblemem: none, target_mem: none)
define void @main() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL3mem.0, align 8, !tbaa !6
  %3 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 30) [ "convergencectrl"(token %1) ]
  %4 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 31) [ "convergencectrl"(token %1) ]
  %5 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 32) [ "convergencectrl"(token %1) ]
  %6 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 33) [ "convergencectrl"(token %1) ]
  %7 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 34) [ "convergencectrl"(token %1) ]
  %8 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 35) [ "convergencectrl"(token %1) ]
  %9 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 36) [ "convergencectrl"(token %1) ]
  %10 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 37) [ "convergencectrl"(token %1) ]
  %11 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 38) [ "convergencectrl"(token %1) ]
  %12 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 39) [ "convergencectrl"(token %1) ]
  %13 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 40) [ "convergencectrl"(token %1) ]
  %14 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 41) [ "convergencectrl"(token %1) ]
  %15 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 42) [ "convergencectrl"(token %1) ]
  %16 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 43) [ "convergencectrl"(token %1) ]
  %17 = load <4 x float>, ptr addrspace(11) %16, align 4, !tbaa !8
  %18 = load <4 x float>, ptr addrspace(11) %15, align 4, !tbaa !8
  %19 = load <4 x float>, ptr addrspace(11) %14, align 4, !tbaa !8
  %20 = load <4 x float>, ptr addrspace(11) %13, align 4, !tbaa !8
  %21 = load <4 x float>, ptr addrspace(11) %12, align 4, !tbaa !8
  %22 = load <4 x float>, ptr addrspace(11) %11, align 4, !tbaa !8
  %23 = load <4 x float>, ptr addrspace(11) %10, align 4, !tbaa !8
  %24 = load <4 x float>, ptr addrspace(11) %9, align 4, !tbaa !8
  %25 = load <4 x float>, ptr addrspace(11) %8, align 4, !tbaa !8
  %26 = load <4 x float>, ptr addrspace(11) %7, align 4, !tbaa !8
  %27 = load <4 x float>, ptr addrspace(11) %6, align 4, !tbaa !8
  %28 = load <4 x float>, ptr addrspace(11) %5, align 4, !tbaa !8
  %29 = load <4 x float>, ptr addrspace(11) %4, align 4, !tbaa !8
  %30 = load <4 x float>, ptr addrspace(11) %3, align 4, !tbaa !8
  %31 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_Z4widej(i32 noundef 50) #5 [ "convergencectrl"(token %1) ]
  %32 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !6
  %33 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %30, %31
  %34 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %33, %17
  %35 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 512) [ "convergencectrl"(token %1) ]
  store <4 x float> %34, ptr addrspace(11) %35, align 4, !tbaa !8
  %36 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %29, %31
  %37 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %36, %18
  %38 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 513) [ "convergencectrl"(token %1) ]
  store <4 x float> %37, ptr addrspace(11) %38, align 4, !tbaa !8
  %39 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %28, %31
  %40 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %39, %19
  %41 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 514) [ "convergencectrl"(token %1) ]
  store <4 x float> %40, ptr addrspace(11) %41, align 4, !tbaa !8
  %42 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %27, %31
  %43 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %42, %20
  %44 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 515) [ "convergencectrl"(token %1) ]
  store <4 x float> %43, ptr addrspace(11) %44, align 4, !tbaa !8
  %45 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %26, %31
  %46 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %45, %21
  %47 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 516) [ "convergencectrl"(token %1) ]
  store <4 x float> %46, ptr addrspace(11) %47, align 4, !tbaa !8
  %48 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %25, %31
  %49 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %48, %22
  %50 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 517) [ "convergencectrl"(token %1) ]
  store <4 x float> %49, ptr addrspace(11) %50, align 4, !tbaa !8
  %51 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %24, %31
  %52 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %51, %23
  %53 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 518) [ "convergencectrl"(token %1) ]
  store <4 x float> %52, ptr addrspace(11) %53, align 4, !tbaa !8
  %54 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %23, %31
  %55 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %54, %24
  %56 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 519) [ "convergencectrl"(token %1) ]
  store <4 x float> %55, ptr addrspace(11) %56, align 4, !tbaa !8
  %57 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %22, %31
  %58 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %57, %25
  %59 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 520) [ "convergencectrl"(token %1) ]
  store <4 x float> %58, ptr addrspace(11) %59, align 4, !tbaa !8
  %60 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %21, %31
  %61 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %60, %26
  %62 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 521) [ "convergencectrl"(token %1) ]
  store <4 x float> %61, ptr addrspace(11) %62, align 4, !tbaa !8
  %63 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %20, %31
  %64 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %63, %27
  %65 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 522) [ "convergencectrl"(token %1) ]
  store <4 x float> %64, ptr addrspace(11) %65, align 4, !tbaa !8
  %66 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %19, %31
  %67 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %66, %28
  %68 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 523) [ "convergencectrl"(token %1) ]
  store <4 x float> %67, ptr addrspace(11) %68, align 4, !tbaa !8
  %69 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %18, %31
  %70 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %69, %29
  %71 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 524) [ "convergencectrl"(token %1) ]
  store <4 x float> %70, ptr addrspace(11) %71, align 4, !tbaa !8
  %72 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %17, %31
  %73 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %72, %30
  %74 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %32, i32 525) [ "convergencectrl"(token %1) ]
  store <4 x float> %73, ptr addrspace(11) %74, align 4, !tbaa !8
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #3

; Function Attrs: convergent nocallback nofree nosync nounwind willreturn memory(none)
declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #0

; Function Attrs: alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_spill.hlsl() #4 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL3mem.0, align 8, !tbaa !6
  ret void
}

attributes #0 = { convergent nocallback nofree nosync nounwind willreturn memory(none) }
attributes #1 = { convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #2 = { convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, inaccessiblemem: none, target_mem: none) "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { nocallback nofree nosync nounwind willreturn memory(none) }
attributes #4 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #5 = { convergent }


!0 = !{!"clang"}
!1 = !{!2, !3, i64 0}
!2 = !{!"__libc_errno", !3, i64 0}
!3 = !{!"int", !4, i64 0}
!4 = !{!"omnipotent char", !5, i64 0}
!5 = !{!"Simple C++ TBAA"}
!6 = !{!7, !4, i64 0}
!7 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !4, i64 0, !4, i64 8}
!8 = !{!4, !4, i64 0}
