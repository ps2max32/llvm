; RUN: opt -mtriple=vu -passes=vu-hlsl-adapter -S < %s | FileCheck %s
; RUN: opt -mtriple=vu -O2 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 | FileCheck %s --check-prefix=ASM

; The functions that vu.hlsli declares without a body, vu::__<name>, are VU
; intrinsics: calls in the entry become llvm.vu.<name>; the copies in
; vu.hlsli's own functions (vu::clipped, with a variable mask) are left. A
; static that the program writes keeps its value from item to item.
;   clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2
;     -finclude-default-header -discard-value-names of
;   namespace vu {
;   void __clip(float3 v, float w);
;   uint __fcand(uint mask);
;   uint clipped(uint mask) { return __fcand(mask); }
;   }
;   cbuffer Frame { float guard; };
;   RWStructuredBuffer<float4> x;
;   static float4 prev = 0;
;   [shader("compute")] [numthreads(1, 1, 1)]
;   void tclip(uint i : SV_DispatchThreadID) {
;       float4 p = x[i];
;       vu::__clip(p.xyz, guard);
;       x[i] = float4(prev.xyz, float(vu::clipped(0x3FFFF)));
;       prev = p;
;   }
; CHECK: @guard = external addrspace(1) global float, !vu.uniform
; CHECK: @_ZL4prev = internal addrspace(5) global <4 x float> zeroinitializer, !vu.carry
; CHECK: @x = external addrspace(4) global [0 x <4 x float>]
; CHECK-LABEL: define void @tclip()
; CHECK:         [[I:%.*]] = call i16 @llvm.vu.item.index()
; CHECK:         [[V:%.*]] = shufflevector <3 x float> {{%.*}}, <3 x float> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 poison>
; CHECK:         [[W:%.*]] = insertelement <4 x float> poison, float {{%.*}}, i64 3
; CHECK:         call void @llvm.vu.clip(<4 x float> [[V]], <4 x float> [[W]])
; CHECK:         call i16 @llvm.vu.fcand(i32 262143)
; CHECK:         load <4 x float>, ptr addrspace(10) addrspacecast (ptr addrspace(5) @_ZL4prev to
; CHECK:         store <4 x float> {{%.*}}, ptr addrspace(10) addrspacecast (ptr addrspace(5) @_ZL4prev to

; A test sees a CLIP 4 cycles after it.
; ASM-LABEL: tclip:
; ASM:         clipw.xyz
; ASM-NOT:     clipw
; ASM:         fcand{{[[:space:]]+}}vi{{[0-9]+}}, 262143

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

%__cblayout_Frame = type <{ float }>

@Frame.cb = internal global target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) poison
@guard = external hidden local_unnamed_addr addrspace(12) global float, align 4
@Frame.str = private unnamed_addr constant [6 x i8] c"Frame\00", align 1
@_ZL1x.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str = private unnamed_addr constant [2 x i8] c"x\00", align 1
@_ZL4prev = internal unnamed_addr addrspace(10) global <4 x float> zeroinitializer, align 4
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_clip.hlsl, ptr null }]
@llvm.compiler.used = appending addrspace(10) global [1 x ptr] [ptr @Frame.cb], section "llvm.metadata"

define hidden spir_func noundef i32 @_ZN2vu7clippedEj(i32 noundef %0) local_unnamed_addr #0 {
  %2 = tail call token @llvm.experimental.convergence.entry()
  %3 = call spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef %0) #7 [ "convergencectrl"(token %2) ]
  ret i32 %3
}

declare token @llvm.experimental.convergence.entry() #1

declare hidden spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef) local_unnamed_addr #2

declare target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32, i32, i32, i32, ptr) #3

define void @tclip() local_unnamed_addr #4 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32 0, i32 0, i32 1, i32 0, ptr nonnull @Frame.str)
  store target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) %2, ptr @Frame.cb, align 8
  %3 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, ptr @_ZL1x.0, align 8, !tbaa !7
  %4 = tail call i32 @llvm.spv.thread.id.i32(i32 0)
  %5 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %3, i32 %4) [ "convergencectrl"(token %1) ]
  %6 = load <4 x float>, ptr addrspace(11) %5, align 4, !tbaa !9
  %7 = shufflevector <4 x float> %6, <4 x float> poison, <3 x i32> <i32 0, i32 1, i32 2>
  %8 = load float, ptr addrspace(12) @guard, align 4, !tbaa !10
  call spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf) %7, float noundef nofpclass(nan inf) %8) #7 [ "convergencectrl"(token %1) ]
  %9 = call spir_func noundef i32 @_ZN2vu7__fcandEj(i32 noundef 262143) #7 [ "convergencectrl"(token %1) ]
  %10 = uitofp reassoc nnan ninf nsz arcp afn i32 %9 to float
  %11 = load <4 x float>, ptr addrspace(10) @_ZL4prev, align 4
  %12 = insertelement <4 x float> %11, float %10, i64 3
  %13 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL1x.0, align 8, !tbaa !7
  %14 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %13, i32 %4) [ "convergencectrl"(token %1) ]
  store <4 x float> %12, ptr addrspace(11) %14, align 4, !tbaa !9
  store <4 x float> %6, ptr addrspace(10) @_ZL4prev, align 4, !tbaa !9
  ret void
}

declare i32 @llvm.spv.thread.id.i32(i32) #5

declare hidden spir_func void @_ZN2vu6__clipEDv3_ff(<3 x float> noundef nofpclass(nan inf), float noundef nofpclass(nan inf)) local_unnamed_addr #2

declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #3

declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #1

define internal spir_func void @_GLOBAL__sub_I_clip.hlsl() #6 {
  %1 = tail call target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32 0, i32 0, i32 1, i32 0, ptr nonnull @Frame.str)
  store target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) %1, ptr @Frame.cb, align 8
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL1x.0, align 8, !tbaa !7
  ret void
}

attributes #0 = { alwaysinline convergent mustprogress norecurse nounwind "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #1 = { convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #2 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #4 = { convergent noinline norecurse nounwind "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #5 = { mustprogress nofree nosync nounwind willreturn memory(none) }
attributes #6 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #7 = { convergent nounwind }

!hlsl.cbs = !{!0}
!llvm.errno.tbaa = !{!2}

!0 = !{ptr @Frame.cb, ptr addrspace(12) @guard}
!1 = !{!"clang version 24.0.0git (https://github.com/ps2max32/llvm 86356347e2871ac983fe2f59b414d9fa8041464d)"}
!2 = !{!3, !4, i64 0}
!3 = !{!"__libc_errno", !4, i64 0}
!4 = !{!"int", !5, i64 0}
!5 = !{!"omnipotent char", !6, i64 0}
!6 = !{!"Simple C++ TBAA"}
!7 = !{!8, !5, i64 0}
!8 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !5, i64 0, !5, i64 8}
!9 = !{!5, !5, i64 0}
!10 = !{!11, !11, i64 0}
!11 = !{!"float", !5, i64 0}
