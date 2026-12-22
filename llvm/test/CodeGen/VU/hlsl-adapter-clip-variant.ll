; RUN: opt -mtriple=vu -passes=vu-hlsl-adapter -S < %s | FileCheck %s
; RUN: opt -mtriple=vu -O2 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 | FileCheck %s --check-prefix=ASM
; RUN: opt -mtriple=vu -O2 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 -filetype=obj | llvm-objdump -r - | FileCheck %s --check-prefix=RELOC
; RUN: opt -mtriple=vu -O2 -vu-indexed=16 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 | FileCheck %s --check-prefix=IDX

; A program with standard outputs and vu.hlsli's clipper (here a stub with its
; arguments) has a second entry that clips: a jump to each, one header.
;   clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl
;     -emit-llvm -O2 -finclude-default-header -discard-value-names of
;   namespace vu {
;   float4 __lq(uint at);
;   void __sq(float4 v, uint at);
;   void __xgkick(uint at);
;   void __clip_batch(uint n, uint out_, uint nreg, uint pos, uint item, uint regs, uint ctx,
;                     uint tag, uint view, uint work, uint none) {
;     for (uint i = 0; i != n; ++i)
;       __sq(__lq(pos + i * item), work + i);
;     __xgkick(tag);
;   }
;   }
;   cbuffer Frame { float4x4 mvp; };
;   struct In { float3 pos : POSITION; };
;   struct Out { float4 pos : SV_Position; };
;   [shader("vertex")]
;   Out svs(In v) {
;     Out o;
;     o.pos = mul(mvp, float4(v.pos, 1));
;     return o;
;   }

; The variant judges the position, keeps it, and sets ADC (bit 15 of w).
; CHECK-LABEL: define void @svs_clip(
; CHECK: call void @llvm.vu.clip(
; CHECK: [[OUT:%.*]] = call i16 @llvm.vu.fcand(i32 262143)
; CHECK: add nuw i16 [[OUT]], 32767
; CHECK: store i16 {{.*}}, ptr addrspace(5) @vu.clip.any
; CHECK: store <4 x float> {{.*}}, ptr addrspace(3) @vu.clip.pos
; CHECK: "vu-clip-room"="44" {{.*}}"vu-clipper"="{{.*}}__clip_batch

; ASM:      b svs
; ASM:      b svs_clip
; ASM-LABEL: {{^}}svs:
; ASM-NOT:  clipw
; ASM-LABEL: {{^}}svs_clip:
; ASM:      clipw.xyz
; ASM:      xgkick
; ASM:      xgkick
; ASM:      #define VU_SVS_CLIP_ENTRY 2
; ASM-NOT:  VU_SVS_CLIP_MVP

; The jumps are resolved: the code is used as it is.
; RELOC-NOT: R_

; An indexed program has no such variant.
; IDX-NOT:  svs_clip
; IDX:      #define VU_SVS_INDEXED 1

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

%__cblayout_Frame = type <{ [4 x <4 x float>] }>

@Frame.cb = internal global target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) poison
@mvp = external hidden local_unnamed_addr addrspace(12) global [4 x <4 x float>], align 4
@Frame.str = private unnamed_addr constant [6 x i8] c"Frame\00", align 1
@POSITION0 = external hidden thread_local local_unnamed_addr addrspace(7) externally_initialized constant <3 x float>, !spirv.Decorations !0
@SV_Position = external hidden thread_local local_unnamed_addr addrspace(8) global <4 x float>, !spirv.Decorations !2
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_t.hlsl, ptr null }]
@llvm.compiler.used = appending addrspace(10) global [1 x ptr] [ptr @Frame.cb], section "llvm.metadata"

; Function Attrs: alwaysinline convergent mustprogress norecurse nounwind
define hidden spir_func void @_ZN2vu12__clip_batchEjjjjjjjjjjj(i32 noundef %0, i32 noundef %1, i32 noundef %2, i32 noundef %3, i32 noundef %4, i32 noundef %5, i32 noundef %6, i32 noundef %7, i32 noundef %8, i32 noundef %9, i32 noundef %10) local_unnamed_addr #0 {
  %12 = tail call token @llvm.experimental.convergence.entry()
  br label %13

13:                                               ; preds = %18, %11
  %14 = phi i32 [ 0, %11 ], [ %23, %18 ]
  %15 = call token @llvm.experimental.convergence.loop() [ "convergencectrl"(token %12) ]
  %16 = icmp eq i32 %14, %0
  br i1 %16, label %17, label %18

17:                                               ; preds = %13
  call spir_func void @_ZN2vu8__xgkickEj(i32 noundef %7) #7 [ "convergencectrl"(token %12) ]
  ret void

18:                                               ; preds = %13
  %19 = mul i32 %14, %4
  %20 = add i32 %19, %3
  %21 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu4__lqEj(i32 noundef %20) #7 [ "convergencectrl"(token %15) ]
  %22 = add i32 %14, %9
  call spir_func void @_ZN2vu4__sqEDv4_fj(<4 x float> noundef nofpclass(nan inf) %21, i32 noundef %22) #7 [ "convergencectrl"(token %15) ]
  %23 = add i32 %14, 1
  br label %13, !llvm.loop !11
}

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.entry() #1

; Function Attrs: convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.loop() #1

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu4__sqEDv4_fj(<4 x float> noundef nofpclass(nan inf), i32 noundef) local_unnamed_addr #2

; Function Attrs: convergent
declare hidden spir_func noundef nofpclass(nan inf) <4 x float> @_ZN2vu4__lqEj(i32 noundef) local_unnamed_addr #2

; Function Attrs: convergent
declare hidden spir_func void @_ZN2vu8__xgkickEj(i32 noundef) local_unnamed_addr #2

; Function Attrs: mustprogress nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32, i32, i32, i32, ptr) #3

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, argmem: none, inaccessiblemem: none, target_mem: none)
define void @svs() local_unnamed_addr #4 {
  %1 = tail call target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32 0, i32 0, i32 1, i32 0, ptr nonnull @Frame.str)
  store target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) %1, ptr @Frame.cb, align 8
  %2 = load <3 x float>, ptr addrspace(7) @POSITION0, align 4
  %3 = load <16 x float>, ptr addrspace(12) @mvp, align 4, !tbaa !13, !noalias !15
  %4 = shufflevector <3 x float> %2, <3 x float> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 poison>
  %5 = insertelement <4 x float> %4, float 1.000000e+00, i64 3
  %6 = tail call reassoc nnan ninf nsz arcp afn <4 x float> @llvm.matrix.multiply.v4f32.v16f32.v4f32(<16 x float> %3, <4 x float> %5, i32 4, i32 4, i32 1)
  store <4 x float> %6, ptr addrspace(8) @SV_Position, align 4
  ret void
}

; Function Attrs: mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none)
declare <4 x float> @llvm.matrix.multiply.v4f32.v16f32.v4f32(<16 x float>, <4 x float>, i32 immarg, i32 immarg, i32 immarg) #5

; Function Attrs: alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_t.hlsl() #6 {
  %1 = tail call target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) @llvm.spv.resource.handlefromimplicitbinding.tspirv.VulkanBuffer_s___cblayout_Frames_2_0t(i32 0, i32 0, i32 1, i32 0, ptr nonnull @Frame.str)
  store target("spirv.VulkanBuffer", %__cblayout_Frame, 2, 0) %1, ptr @Frame.cb, align 8
  ret void
}

attributes #0 = { alwaysinline convergent mustprogress norecurse nounwind "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #1 = { convergent mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #2 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { mustprogress nocallback nofree nosync nounwind willreturn memory(none) }
attributes #4 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(readwrite, argmem: none, inaccessiblemem: none, target_mem: none) "hlsl.shader"="vertex" "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #5 = { mustprogress nocallback nofree nosync nounwind speculatable willreturn memory(none) }
attributes #6 = { alwaysinline mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="false" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #7 = { convergent nounwind }

!hlsl.cbs = !{!4}
!llvm.errno.tbaa = !{!6}

!0 = !{!1}
!1 = !{i32 30, i32 0}
!2 = !{!3}
!3 = !{i32 11, i32 0}
!4 = !{ptr @Frame.cb, ptr addrspace(12) @mvp}
!6 = !{!7, !8, i64 0}
!7 = !{!"__libc_errno", !8, i64 0}
!8 = !{!"int", !9, i64 0}
!9 = !{!"omnipotent char", !10, i64 0}
!10 = !{!"Simple C++ TBAA"}
!11 = distinct !{!11, !12}
!12 = !{!"llvm.loop.mustprogress"}
!13 = !{!14, !14, i64 0}
!14 = !{!"float", !9, i64 0}
!15 = !{!16}
!16 = distinct !{!16, !17, !"_Z3svs2In: argument 0"}
!17 = distinct !{!17, i1 true, !"_Z3svs2In"}
