; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s 2>&1 | FileCheck %s

; The place of the uniforms is known before the program's memory is read:
; ITOP and constants. (hlsl-adapter-memory-entries.ll has the command.)
;   #include "vu.hlsli"
;   VU_MEMORY(mem);
;   namespace vu { void __uniforms_at(uint at); }
;   cbuffer U { float4 scale; };
;   [shader("compute")]
;   [numthreads(1, 1, 1)]
;   void bad() {
;       vu::__uniforms_at(asuint(mem[0].x));
;       mem[1] = scale;
;   }

; CHECK: error: {{.*}}the place of the uniforms is given at the start of the program, from ITOP and constants

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

%__cblayout_U = type <{ <4 x float> }>

@_ZL3mem.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str = private unnamed_addr constant [4 x i8] c"mem\00", align 1
@U.cb = internal global target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) poison
@scale = external hidden local_unnamed_addr addrspace(12) global <4 x float>, align 4
@U.str = private unnamed_addr constant [2 x i8] c"U\00", align 1
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_bad.hlsl, ptr null }]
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

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32, i32, i32, i32, ptr) #4

; Function Attrs: convergent noinline norecurse nounwind
define void @bad() local_unnamed_addr #5 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL3mem.0, align 8, !tbaa !7
  %3 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %3, ptr @U.cb, align 8
  %4 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, i32 0) [ "convergencectrl"(token %1) ]
  %5 = load i32, ptr addrspace(11) %4, align 4
  call spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef %5) #7 [ "convergencectrl"(token %1) ]
  %6 = load <4 x float>, ptr addrspace(12) @scale, align 4, !tbaa !9
  %7 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !7
  %8 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %7, i32 1) [ "convergencectrl"(token %1) ]
  store <4 x float> %6, ptr addrspace(11) %8, align 4, !tbaa !9
  ret void
}

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu13__uniforms_atEj(i32 noundef) local_unnamed_addr #3

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #4

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #1

; Function Attrs: alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_bad.hlsl() #6 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL3mem.0, align 8, !tbaa !7
  %2 = tail call target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Us_2_0t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @U.str)
  store target("spirv.VulkanBuffer", %__cblayout_U, 2, 0) %2, ptr @U.cb, align 8
  ret void
}

attributes #0 = { alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #1 = { convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #2 = { alwaysinline convergent mustprogress norecurse nounwind "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #4 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #5 = { convergent noinline norecurse nounwind "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #6 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #7 = { convergent nounwind }

!hlsl.cbs = !{!0}
!llvm.ident = !{!1}
!llvm.errno.tbaa = !{!2}

!0 = !{ptr @U.cb, ptr addrspace(12) @scale}
!1 = !{!"clang version 24.0.0git (https://github.com/ps2max32/llvm 9391c5fa66ff7743e2b7a162be8995ce8913758a)"}
!2 = !{!3, !4, i64 0}
!3 = !{!"__libc_errno", !4, i64 0}
!4 = !{!"int", !5, i64 0}
!5 = !{!"omnipotent char", !6, i64 0}
!6 = !{!"Simple C++ TBAA"}
!7 = !{!8, !5, i64 0}
!8 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !5, i64 0, !5, i64 8}
!9 = !{!5, !5, i64 0}
