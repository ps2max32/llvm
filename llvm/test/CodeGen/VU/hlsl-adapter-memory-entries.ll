; RUN: opt -mtriple=vu -passes=vu-hlsl-adapter -S < %s | FileCheck %s
; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s | FileCheck %s --check-prefix=ENTRY
; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 | FileCheck %s --check-prefix=ASM

; Two compute programs over VU data memory in one module, one of which calls a
; vertex shader as a function: the code starts with a jump to each, and they
; have one layout of the uniforms, which each program places itself
; (vu::uniforms_at). transpose() is a shuffle. vu::viewport goes to the columns
; of the matrix, once per draw. clang -cc1 -triple
; spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2
; -finclude-default-header -discard-value-names of (vu.hlsli's functions):
;   #include "vu.hlsli"
;   VU_MEMORY(mem);
;   namespace vu {
;   void __uniforms_at(uint at);
;   float4 __viewport(float4 p, float4 scale, float4 move);
;   }
;   cbuffer U { row_major float4x4 m; float4 scale, move; };
;   struct O { float4 pos : SV_Position; };
;   [shader("vertex")]
;   O vs(float3 p : POSITION) { O o; o.pos = mul(transpose(m), float4(p, 1)); return o; }
;   [shader("compute")]
;   [numthreads(1, 1, 1)]
;   void one() {
;       vu::__uniforms_at(vu::xitop() + 1);
;       uint n = asuint(mem[0].x);
;       for (uint i = 0; i < n; ++i)
;           mem[200 + i] = vu::__viewport(vs(mem[1 + i].xyz).pos, scale, move);
;   }
;   [shader("compute")]
;   [numthreads(1, 1, 1)]
;   void two() {
;       vu::__uniforms_at(vu::xitop() + 1);
;       mem[0] = scale;
;   }

; The vertex shader's own entry, its inputs and outputs are gone.
; CHECK-NOT: addrspace(7)
; CHECK-NOT: addrspace(8)
; CHECK-NOT: @vs(
; CHECK: define void @one() {{.*}}#[[A:[0-9]+]]
; CHECK: call void @llvm.vu.uniforms.at(i16
; CHECK-NOT: llvm.matrix.transpose
; CHECK: define void @two() {{.*}}#[[A]]
; CHECK: call void @llvm.vu.uniforms.at(i16
; CHECK: attributes #[[A]] = {{.*}}"vu-entry"="compute"

; ENTRY: nop\09b one
; ENTRY: nop\09b two
; ENTRY: #define VU_ONE_SCALE 4\0A
; ENTRY-SAME: #define VU_ONE_UNI_QW 6
; ENTRY-SAME: #define VU_ONE_ENTRY 0
; ENTRY-SAME: #define VU_TWO_M 0\0A#define VU_TWO_SCALE 4\0A#define VU_TWO_MOVE 5\0A
; ENTRY-SAME: #define VU_TWO_UNI_QW 6
; ENTRY-SAME: #define VU_TWO_ENTRY 2

; The matrix and the viewport are read from ITOP + 1 on and multiplied before
; the loop; in it a vertex is four products.
; ASM-LABEL: one:
; ASM: xitop [[C:vi[0-9]+]]
; ASM: lq.xyzw vf{{[0-9]+}}, 5([[C]])
; ASM: Inner Loop Header
; ASM: mulaw.xyzw
; ASM: maddax.xyzw
; ASM-NEXT: madday.xyzw
; ASM-NEXT: maddz.xyzw
; ASM-NOT: {{mul\.|mulx}}
; ASM: ibne
; ASM-LABEL: two:
; ASM: xitop [[D:vi[0-9]+]]
; ASM: lq.xyzw vf{{[0-9]+}}, 5([[D]])

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

%__cblayout_U = type <{ [4 x <4 x float>], <4 x float>, <4 x float> }>

@_ZL3mem.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str = private unnamed_addr constant [4 x i8] c"mem\00", align 1
@U.cb = internal global target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) poison
@m = external hidden local_unnamed_addr addrspace(12) global [4 x <4 x float>], align 4
@scale = external hidden local_unnamed_addr addrspace(12) global <4 x float>, align 4
@move = external hidden local_unnamed_addr addrspace(12) global <4 x float>, align 4
@U.str = private unnamed_addr constant [2 x i8] c"U\00", align 1
@POSITION0 = external hidden thread_local local_unnamed_addr addrspace(7) externally_initialized constant <3 x float>, !spirv.Decorations !0
@SV_Position = external hidden thread_local local_unnamed_addr addrspace(8) global <4 x float>, !spirv.Decorations !2
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_two.hlsl, ptr null }]
@llvm.compiler.used = appending addrspace(10) global [1 x ptr] [ptr @U.cb], section "llvm.metadata"

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef <4 x i32> @_ZN2vu5ftoi4EDv4_f(<4 x float> noundef nofpclass(nan inf) %0) local_unnamed_addr #0 {
  %2 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %0, splat (float 1.600000e+01)
  %3 = fptosi <4 x float> %2 to <4 x i32>
  ret <4 x i32> %3
}

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.entry() #1

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef <4 x i32> @_ZN2vu6ftoi12EDv4_f(<4 x float> noundef nofpclass(nan inf) %0) local_unnamed_addr #0 {
  %2 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %0, splat (float 4.096000e+03)
  %3 = fptosi <4 x float> %2 to <4 x i32>
  ret <4 x i32> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef <4 x i32> @_ZN2vu6ftoi15EDv4_f(<4 x float> noundef nofpclass(nan inf) %0) local_unnamed_addr #0 {
  %2 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %0, splat (float 3.276800e+04)
  %3 = fptosi <4 x float> %2 to <4 x i32>
  ret <4 x i32> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu5itof4EDv4_i(<4 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <4 x i32> %0 to <4 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %2, splat (float 6.250000e-02)
  ret <4 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu6itof12EDv4_i(<4 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <4 x i32> %0 to <4 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %2, splat (float f0x39800000)
  ret <4 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu6itof15EDv4_i(<4 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <4 x i32> %0 to <4 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %2, splat (float f0x38000000)
  ret <4 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <3 x float> @_ZN2vu5itof4EDv3_i(<3 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <3 x i32> %0 to <3 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <3 x float> %2, splat (float 6.250000e-02)
  ret <3 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <3 x float> @_ZN2vu6itof12EDv3_i(<3 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <3 x i32> %0 to <3 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <3 x float> %2, splat (float f0x39800000)
  ret <3 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <3 x float> @_ZN2vu6itof15EDv3_i(<3 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <3 x i32> %0 to <3 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <3 x float> %2, splat (float f0x38000000)
  ret <3 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef nofpclass(nan inf) <2 x float> @_ZN2vu6itof12EDv2_i(<2 x i32> noundef %0) local_unnamed_addr #0 {
  %2 = sitofp reassoc nnan ninf nsz arcp afn <2 x i32> %0 to <2 x float>
  %3 = fmul reassoc nnan ninf nsz arcp afn <2 x float> %2, splat (float f0x39800000)
  ret <2 x float> %3
}

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef <4 x i32> @_ZN2vu5rgba8EDv4_f(<4 x float> noundef nofpclass(nan inf) %0) local_unnamed_addr #0 {
  %2 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %0, splat (float f0x4B400000)
  %3 = bitcast <4 x float> %2 to <4 x i32>
  ret <4 x i32> %3
}

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu4clipEDv3_ff(<3 x float> noundef nofpclass(nan inf) %0, float noundef nofpclass(nan inf) %1) local_unnamed_addr #2 {
  %3 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf) %0, float noundef nofpclass(nan inf) %1) #9 [ "convergencectrl"(token %3) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf), float noundef nofpclass(nan inf)) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu7clippedEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef %0) #9 [ "convergencectrl"(token %2) ]
  ret i32 %3
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu11clipped_allEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef i32 @_ZN2vu6__fcorEj(i32 noundef %0) #9 [ "convergencectrl"(token %2) ]
  ret i32 %3
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu6__fcorEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu10clip_flagsEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu7__fcgetEv() #9 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__fcgetEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu16clipped_triangleEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu11__fcand_triEv() #9 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu11__fcand_triEv() local_unnamed_addr #3

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none)
define hidden spir_func noundef range(i32 -2147450881, -2147483648) i32 @_ZN2vu3adcEj(i32 noundef %0) local_unnamed_addr #0 {
  %2 = add nsw i32 %0, 32767
  ret i32 %2
}

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu4xtopEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu6__xtopEv() #9 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu6__xtopEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu5xitopEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu7__xitopEv() #9 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__xitopEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu6xgkickEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu8__xgkickEj(i32 noundef %0) #9 [ "convergencectrl"(token %2) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu8__xgkickEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu5yieldEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu7__yieldEv() #9 [ "convergencectrl"(token %1) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu7__yieldEv() local_unnamed_addr #3

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32, i32, i32, i32, ptr) #4

; Function Attrs: convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, argmem: none, inaccessiblemem: none, target_mem: none)
define void @vs() local_unnamed_addr #5 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL3mem.0, align 8, !tbaa !11
  %2 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %2, ptr @U.cb, align 8
  %3 = load <3 x float>, ptr addrspace(7) @POSITION0, align 4
  %4 = shufflevector <3 x float> %3, <3 x float> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 poison>
  %5 = load <16 x float>, ptr addrspace(12) @m, align 4, !tbaa !13, !noalias !15
  %6 = insertelement <4 x float> %4, float 1.000000e+00, i64 3
  %7 = tail call reassoc nnan ninf nsz arcp afn <4 x float> @llvm.matrix.multiply.v4f32.v16f32.v4f32(<16 x float> %5, <4 x float> %6, i32 4, i32 4, i32 1)
  store <4 x float> %7, ptr addrspace(8) @SV_Position, align 4
  ret void
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare <4 x float> @llvm.matrix.multiply.v4f32.v16f32.v4f32(<16 x float>, <4 x float>, i32 immarg, i32 immarg, i32 immarg) #6

; Function Attrs: convergent noinline norecurse nounwind
define void @one() local_unnamed_addr #7 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL3mem.0, align 8, !tbaa !11
  %3 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %3, ptr @U.cb, align 8
  %4 = call spir_func noundef i32 @_ZN2vu7__xitopEv() #9 [ "convergencectrl"(token %1) ]
  %5 = add i32 %4, 1
  call spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef %5) #9 [ "convergencectrl"(token %1) ]
  %6 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !11
  %7 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %6, i32 0) [ "convergencectrl"(token %1) ]
  %8 = load i32, ptr addrspace(11) %7, align 4
  br label %9

9:                                                ; preds = %14, %0
  %10 = phi target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) [ %6, %0 ], [ %25, %14 ]
  %11 = phi i32 [ 0, %0 ], [ %15, %14 ]
  %12 = call token @llvm.experimental.convergence.loop() [ "convergencectrl"(token %1) ]
  %13 = icmp eq i32 %11, %8
  br i1 %13, label %27, label %14

14:                                               ; preds = %9
  %15 = add i32 %11, 1
  %16 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %10, i32 %15) [ "convergencectrl"(token %12) ]
  %17 = load <4 x float>, ptr addrspace(11) %16, align 4
  %18 = load <16 x float>, ptr addrspace(12) @m, align 4, !tbaa !13, !noalias !18
  %19 = insertelement <4 x float> %17, float 1.000000e+00, i64 3
  %20 = tail call reassoc nnan ninf nsz arcp afn <4 x float> @llvm.matrix.multiply.v4f32.v16f32.v4f32(<16 x float> %18, <4 x float> %19, i32 4, i32 4, i32 1)
  %21 = load <4 x float>, ptr addrspace(12) @scale, align 4, !tbaa !21
  %22 = load <4 x float>, ptr addrspace(12) @move, align 4, !tbaa !21
  %23 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu10__viewportEDv4_fS0_S0_(<4 x float> noundef nofpclass(nan inf) %20, <4 x float> noundef nofpclass(nan inf) %21, <4 x float> noundef nofpclass(nan inf) %22) #9 [ "convergencectrl"(token %12) ]
  %24 = add i32 %11, 200
  %25 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !11
  %26 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %25, i32 %24) [ "convergencectrl"(token %12) ]
  store <4 x float> %23, ptr addrspace(11) %26, align 4, !tbaa !21
  br label %9, !llvm.loop !22

27:                                               ; preds = %9
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.loop() #1

; Function Attrs: convergent
declare hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu10__viewportEDv4_fS0_S0_(<4 x float> noundef nofpclass(nan inf), <4 x float> noundef nofpclass(nan inf), <4 x float> noundef nofpclass(nan inf)) local_unnamed_addr #3

; Function Attrs: convergent noinline norecurse nounwind
define void @two() local_unnamed_addr #7 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL3mem.0, align 8, !tbaa !11
  %3 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %3, ptr @U.cb, align 8
  %4 = call spir_func noundef i32 @_ZN2vu7__xitopEv() #9 [ "convergencectrl"(token %1) ]
  %5 = add i32 %4, 1
  call spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef %5) #9 [ "convergencectrl"(token %1) ]
  %6 = load <4 x float>, ptr addrspace(12) @scale, align 4, !tbaa !21
  %7 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !11
  %8 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %7, i32 0) [ "convergencectrl"(token %1) ]
  store <4 x float> %6, ptr addrspace(11) %8, align 4, !tbaa !21
  ret void
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #4

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #1

; Function Attrs: alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_two.hlsl() #8 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL3mem.0, align 8, !tbaa !11
  %2 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %2, ptr @U.cb, align 8
  ret void
}

attributes #0 = { alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #1 = { convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #2 = { alwaysinline convergent mustprogress norecurse nounwind "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #4 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #5 = { convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, argmem: none, inaccessiblemem: none, target_mem: none) "hlsl.shader"="vertex" "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #6 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }
attributes #7 = { convergent noinline norecurse nounwind "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #8 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #9 = { convergent nounwind }

!hlsl.cbs = !{!4}
!llvm.ident = !{!5}
!llvm.errno.tbaa = !{!6}

!0 = !{!1}
!1 = !{i32 30, i32 0}
!2 = !{!3}
!3 = !{i32 11, i32 0}
!4 = !{ptr @U.cb, ptr addrspace(12) @m, ptr addrspace(12) @scale, ptr addrspace(12) @move}
!5 = !{!"clang version 24.0.0git (https://github.com/ps2max32/llvm 9391c5fa66ff7743e2b7a162be8995ce8913758a)"}
!6 = !{!7, !8, i64 0}
!7 = !{!"__libc_errno", !8, i64 0}
!8 = !{!"int", !9, i64 0}
!9 = !{!"omnipotent char", !10, i64 0}
!10 = !{!"Simple C++ TBAA"}
!11 = !{!12, !9, i64 0}
!12 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !9, i64 0, !9, i64 8}
!13 = !{!14, !14, i64 0}
!14 = !{!"float", !9, i64 0}
!15 = !{!16}
!16 = distinct !{!16, !17, !"_Z2vsDv3_f: argument 0"}
!17 = distinct !{!17, i1 true, !"_Z2vsDv3_f"}
!18 = !{!19}
!19 = distinct !{!19, !20, !"_Z2vsDv3_f: argument 0"}
!20 = distinct !{!20, i1 true, !"_Z2vsDv3_f"}
!21 = !{!9, !9, i64 0}
!22 = distinct !{!22, !23}
!23 = !{!"llvm.loop.mustprogress"}
