; RUN: opt -mtriple=vu -passes=vu-hlsl-adapter,vu-entry-lowering -S < %s | FileCheck %s
; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 | FileCheck %s --check-prefix=ASM

; Views of VU data memory (registers 1, 2, ... of space 1): the loads and
; stores of one do not alias those of another; those of register 0 may alias
; all. vu::any_w: nothing computes w. vu::small: a signed conversion. The
; command is in hlsl-adapter-memory-entries.ll.
;   #include "vu.hlsli"
;   VU_MEMORY(mem);
;   VU_MEMORY_VIEW(from, 1);
;   VU_MEMORY_VIEW(to, 2);
;   [shader("compute")]
;   [numthreads(1, 1, 1)]
;   void views() {
;       uint n = asuint(mem[0].x), a = 1, b = 300;
;       for (uint i = 0; i < n; ++i, a += 1, b += 2) {
;           float4 v = from[a];
;           to[b] = vu::any_w(float4(v.xy, 1, v.w * 3));
;           to[b + 1] = float4(vu::small(asuint(v)));
;       }
;   }

; CHECK: load <4 x float>, {{.*}}!alias.scope ![[A:[0-9]+]], !noalias ![[NA:[0-9]+]]
; CHECK: store <4 x float> {{.*}}!alias.scope ![[B:[0-9]+]], !noalias ![[NB:[0-9]+]]
; CHECK: sitofp
; CHECK: store <4 x float> {{.*}}!alias.scope ![[B]], !noalias ![[NB]]
; CHECK: ![[A]] = !{![[V1:[0-9]+]],
; CHECK: ![[NA]] = !{![[V2:[0-9]+]],
; CHECK: ![[B]] = !{![[V2]],
; CHECK: ![[NB]] = !{![[V1]],

; The product for w is gone, and the loop is pipelined: it loads the next
; vertices before it has stored this one.
; ASM-LABEL: views:
; ASM-NOT: mul
; ASM: Inner Loop Header
; ASM-NEXT: itof0.xyzw {{vf[0-9]+}}, [[V:vf[0-9]+]] lq.xyzw [[V]], 1(

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

@.str = private unnamed_addr constant [4 x i8] c"mem\00", align 1
@_ZL4from.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str.2 = private unnamed_addr constant [5 x i8] c"from\00", align 1
@_ZL2to.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str.4 = private unnamed_addr constant [3 x i8] c"to\00", align 1
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_views.hlsl, ptr null }]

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
  call spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf) %0, float noundef nofpclass(nan inf) %1) #7 [ "convergencectrl"(token %3) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf), float noundef nofpclass(nan inf)) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu7clippedEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret i32 %3
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu11clipped_allEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef i32 @_ZN2vu6__fcorEj(i32 noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret i32 %3
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu6__fcorEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu10clip_flagsEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu7__fcgetEv() #7 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__fcgetEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu16clipped_triangleEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu11__fcand_triEv() #7 [ "convergencectrl"(token %1) ]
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
  %2 = call spir_func noundef i32 @_ZN2vu6__xtopEv() #7 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu6__xtopEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef i32 @_ZN2vu5xitopEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = call spir_func noundef i32 @_ZN2vu7__xitopEv() #7 [ "convergencectrl"(token %1) ]
  ret i32 %2
}

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu7__xitopEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu6xgkickEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu8__xgkickEj(i32 noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu8__xgkickEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu5yieldEv() local_unnamed_addr #2 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu7__yieldEv() #7 [ "convergencectrl"(token %1) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu7__yieldEv() local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu11uniforms_atEj(i32 noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  call spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef <4 x i32> @_ZN2vu5smallEDv4_j(<4 x i32> noundef %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef <4 x i32> @_ZN2vu7__smallEDv4_j(<4 x i32> noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret <4 x i32> %3
}

; Function Attrs: convergent
declare hidden spir_func noundef <4 x i32> @_ZN2vu7__smallEDv4_j(<4 x i32> noundef) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu5any_wEDv4_f(<4 x float> noundef nofpclass(nan inf) %0) local_unnamed_addr #2 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu7__any_wEDv4_f(<4 x float> noundef nofpclass(nan inf) %0) #7 [ "convergencectrl"(token %2) ]
  ret <4 x float> %3
}

; Function Attrs: convergent
declare hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu7__any_wEDv4_f(<4 x float> noundef nofpclass(nan inf)) local_unnamed_addr #3

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu8viewportEDv4_fS0_S0_(<4 x float> noundef nofpclass(nan inf) %0, <4 x float> noundef nofpclass(nan inf) %1, <4 x float> noundef nofpclass(nan inf) %2) local_unnamed_addr #2 {
  %4 = tail call token @llvm.experimental.convergence.entry()
  %5 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu10__viewportEDv4_fS0_S0_(<4 x float> noundef nofpclass(nan inf) %0, <4 x float> noundef nofpclass(nan inf) %1, <4 x float> noundef nofpclass(nan inf) %2) #7 [ "convergencectrl"(token %4) ]
  ret <4 x float> %5
}

; Function Attrs: convergent
declare hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu10__viewportEDv4_fS0_S0_(<4 x float> noundef nofpclass(nan inf), <4 x float> noundef nofpclass(nan inf), <4 x float> noundef nofpclass(nan inf)) local_unnamed_addr #3

; Function Attrs: convergent noinline norecurse nounwind
define void @views() local_unnamed_addr #4 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  %3 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 1, i32 1, i32 0, ptr nonnull @.str.2)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, ptr @_ZL4from.0, align 8, !tbaa !6
  %4 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 2, i32 1, i32 0, ptr nonnull @.str.4)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, ptr @_ZL2to.0, align 8, !tbaa !6
  %5 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 0) [ "convergencectrl"(token %1) ]
  %6 = load i32, ptr addrspace(11) %5, align 4
  %7 = add i32 %6, 1
  br label %8

8:                                                ; preds = %13, %0
  %9 = phi i32 [ 1, %0 ], [ %30, %13 ]
  %10 = phi i32 [ 300, %0 ], [ %31, %13 ]
  %11 = call token @llvm.experimental.convergence.loop() [ "convergencectrl"(token %1) ]
  %12 = icmp eq i32 %9, %7
  br i1 %12, label %32, label %13

13:                                               ; preds = %8
  %14 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL4from.0, align 8, !tbaa !6
  %15 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %14, i32 %9) [ "convergencectrl"(token %11) ]
  %16 = load <4 x float>, ptr addrspace(11) %15, align 4, !tbaa !8
  %17 = insertelement <4 x float> %16, float 1.000000e+00, i64 2
  %18 = extractelement <4 x float> %16, i64 3
  %19 = fmul reassoc nnan ninf nsz arcp afn float %18, 3.000000e+00
  %20 = insertelement <4 x float> %17, float %19, i64 3
  %21 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu7__any_wEDv4_f(<4 x float> noundef nofpclass(nan inf) %20) #7 [ "convergencectrl"(token %11) ]
  %22 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL2to.0, align 8, !tbaa !6
  %23 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %22, i32 %10) [ "convergencectrl"(token %11) ]
  store <4 x float> %21, ptr addrspace(11) %23, align 4, !tbaa !8
  %24 = bitcast <4 x float> %16 to <4 x i32>
  %25 = call spir_func noundef <4 x i32> @_ZN2vu7__smallEDv4_j(<4 x i32> noundef %24) #7 [ "convergencectrl"(token %11) ]
  %26 = uitofp reassoc nnan ninf nsz arcp afn <4 x i32> %25 to <4 x float>
  %27 = or disjoint i32 %10, 1
  %28 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL2to.0, align 8, !tbaa !6
  %29 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %28, i32 %27) [ "convergencectrl"(token %11) ]
  store <4 x float> %26, ptr addrspace(11) %29, align 4, !tbaa !8
  %30 = add i32 %9, 1
  %31 = add i32 %10, 2
  br label %8, !llvm.loop !9

32:                                               ; preds = %8
  ret void
}

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.loop() #1

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #5

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #1

; Function Attrs: alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_views.hlsl() #6 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 1, i32 1, i32 0, ptr nonnull @.str.2)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL4from.0, align 8, !tbaa !6
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 2, i32 1, i32 0, ptr nonnull @.str.4)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL2to.0, align 8, !tbaa !6
  ret void
}

attributes #0 = { alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #1 = { convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #2 = { alwaysinline convergent mustprogress norecurse nounwind "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #4 = { convergent noinline norecurse nounwind "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #5 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #6 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #7 = { convergent nounwind }

!llvm.ident = !{!0}
!llvm.errno.tbaa = !{!1}

!0 = !{!"clang version 24.0.0git (https://github.com/ps2max32/llvm 9391c5fa66ff7743e2b7a162be8995ce8913758a)"}
!1 = !{!2, !3, i64 0}
!2 = !{!"__libc_errno", !3, i64 0}
!3 = !{!"int", !4, i64 0}
!4 = !{!"omnipotent char", !5, i64 0}
!5 = !{!"Simple C++ TBAA"}
!6 = !{!7, !4, i64 0}
!7 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !4, i64 0, !4, i64 8}
!8 = !{!4, !4, i64 0}
!9 = distinct !{!9, !10}
!10 = !{!"llvm.loop.mustprogress"}
