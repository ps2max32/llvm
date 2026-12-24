; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s | FileCheck %s --check-prefix=IR
; RUN: opt -mtriple=vu -O2 -vu-cpu=vu1 -S < %s | llc -mtriple=vu -mcpu=vu1 -O3 -verify-machineinstrs | FileCheck %s

; Functions that stay one (noinline), which two programs share. Arguments and
; results are in registers, structs and inout and out parameters too. A program
; keeps its values in the registers that the function does not use.
; clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2
; -finclude-default-header -discard-value-names of (vu.hlsli's functions):
;   #include "vu.hlsli"
;   #define FN __attribute__((noinline))
;   VU_MEMORY(mem);
;   struct V { float4 p; float3 n; uint i; float s; };
;   FN float4 leaf(uint at, float4 v) { return mem[at] * v + v.wzyx; }
;   FN float4 nest(uint at, float4 v) { float4 r = leaf(at, v); return leaf(at + 1, r) + v; }
;   FN void change(inout V v, uint k, out float2 e) { v.p = v.p * v.s; v.i += k; e = v.n.xy; }
;   [shader("compute")] [numthreads(1,1,1)] void one() {
;       uint n = vu::xtop();
;       for (uint i = 0; i < n; ++i) mem[200 + i] = nest(i, mem[100 + i]);
;   }
;   [shader("compute")] [numthreads(1,1,1)] void two() {
;       V v; float2 e;
;       v.p = leaf(4, mem[1]); v.n = mem[2].xyz; v.s = mem[2].w; v.i = vu::xtop();
;       change(v, 3, e);
;       mem[v.i] = v.p + e.xyxy;
;   }

; IR-DAG: define internal fastcc <4 x float> @_Z4leafjDv4_f(i16 {{[^,]*}}, <4 x float> {{[^,]*}})
; IR-DAG: define internal fastcc { <4 x float>, i16, <4 x float> } @_Z6changeR1VjRDv2_f(<4 x float> {{[^,]*}}, <4 x float> {{[^,]*}}, i16 {{[^,]*}}, float {{[^,]*}})

; CHECK:      nop b one
; CHECK-NEXT: nop nop
; CHECK-NEXT: nop b two
; CHECK-NEXT: nop nop

; CHECK-LABEL: _Z4leafjDv4_f:
; CHECK:       lq.xyzw vf3, 0(vi2)
; CHECK:       jr vi15
; CHECK-NEXT:  madd.xyzw vf1, vf3, vf1 nop
; CHECK-NEXT:  .Lfunc_end

; The return address goes to a register that leaf does not use, and so does a.
; CHECK-LABEL: _Z4nestjDv4_f:
; CHECK:       nop iaddiu vi1, vi15, 0
; CHECK-NEXT:  nop bal vi15, _Z4leafjDv4_f
; CHECK-NEXT:  nop move.xyzw vf4, vf1
; CHECK-NEXT:  nop bal vi15, _Z4leafjDv4_f
; CHECK-NEXT:  nop iaddi vi2, vi2, 1
; A return does not come right after a call's delay slot.
; CHECK-NEXT:  nop nop
; CHECK-NEXT:  add.xyzw vf1, vf1, vf4 jr vi1
; CHECK-NEXT:  nop nop

; CHECK-LABEL: one:
; CHECK:       nop lq.xyzw vf1, 100(vi3)
; CHECK-NEXT:  nop bal vi15, _Z4nestjDv4_f
; CHECK-NEXT:  nop iaddiu vi2, vi3, 0
; CHECK-NEXT:  nop sq.xyzw vf1, 200(vi3)

; CHECK-LABEL: _Z6changeR1VjRDv2_f:
; CHECK:       mulx.xyzw vf1, vf1, vf3x jr vi15
; CHECK-NEXT:  nop iaddi vi2, vi2, 3

; CHECK-LABEL: two:
; CHECK:       bal vi15, _Z4leafjDv4_f
; CHECK:       bal vi15, _Z6changeR1VjRDv2_f
; CHECK:       nop sq.xyzw vf1, 0(vi2)

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

%struct.V = type { <4 x float>, <3 x float>, i32, float }

@_ZL3mem.0 = internal unnamed_addr global target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) poison, align 8
@.str = private unnamed_addr constant [4 x i8] c"mem\00", align 1
@llvm.global_ctors = appending addrspace(10) global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @_GLOBAL__sub_I_calls.hlsl, ptr null }]

; Function Attrs: convergent nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.entry() #0

; Function Attrs: convergent
declare hidden spir_func noundef i32 @_ZN2vu6__xtopEv() local_unnamed_addr #1

; Function Attrs: convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read, inaccessiblemem: none, target_mem: none)
define internal spir_func noundef nofpclass(nan inf) <4 x float> @_Z4leafjDv4_f(i32 noundef %0, <4 x float> noundef nofpclass(nan inf) %1) local_unnamed_addr #2 {
  %3 = tail call token @llvm.experimental.convergence.entry()
  %4 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !6
  %5 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, i32 %0) [ "convergencectrl"(token %3) ]
  %6 = load <4 x float>, ptr addrspace(11) %5, align 4, !tbaa !8
  %7 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %6, %1
  %8 = shufflevector <4 x float> %1, <4 x float> poison, <4 x i32> <i32 3, i32 2, i32 1, i32 0>
  %9 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %7, %8
  ret <4 x float> %9
}

; Function Attrs: convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read, inaccessiblemem: none, target_mem: none)
define internal spir_func noundef nofpclass(nan inf) <4 x float> @_Z4nestjDv4_f(i32 noundef %0, <4 x float> noundef nofpclass(nan inf) %1) local_unnamed_addr #2 {
  %3 = tail call token @llvm.experimental.convergence.entry()
  %4 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_Z4leafjDv4_f(i32 noundef %0, <4 x float> noundef nofpclass(nan inf) %1) #8 [ "convergencectrl"(token %3) ]
  %5 = add i32 %0, 1
  %6 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_Z4leafjDv4_f(i32 noundef %5, <4 x float> noundef nofpclass(nan inf) %4) #8 [ "convergencectrl"(token %3) ]
  %7 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %6, %1
  ret <4 x float> %7
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.start.p0(ptr captures(none)) #3

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(argmem: readwrite)
declare void @llvm.lifetime.end.p0(ptr captures(none)) #3

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite)
define internal spir_func void @_Z6changeR1VjRDv2_f(ptr noalias nofree noundef nonnull align 1 captures(none) dereferenceable(36) %0, i32 noundef %1, ptr noalias nofree noundef nonnull writeonly align 4 captures(none) dereferenceable(8) initializes((0, 8)) %2) local_unnamed_addr #4 {
  %4 = load <4 x float>, ptr %0, align 1, !tbaa !8
  %5 = getelementptr inbounds nuw i8, ptr %0, i64 32
  %6 = load float, ptr %5, align 1, !tbaa !9
  %7 = insertelement <4 x float> poison, float %6, i64 0
  %8 = shufflevector <4 x float> %7, <4 x float> poison, <4 x i32> zeroinitializer
  %9 = fmul reassoc nnan ninf nsz arcp afn <4 x float> %8, %4
  store <4 x float> %9, ptr %0, align 1, !tbaa !8
  %10 = getelementptr inbounds nuw i8, ptr %0, i64 28
  %11 = load i32, ptr %10, align 1, !tbaa !12
  %12 = add i32 %11, %1
  store i32 %12, ptr %10, align 1, !tbaa !12
  %13 = getelementptr inbounds nuw i8, ptr %0, i64 16
  %14 = load <2 x float>, ptr %13, align 1
  store <2 x float> %14, ptr %2, align 4, !tbaa !8
  ret void
}

; Function Attrs: convergent noinline norecurse nounwind
define void @one() local_unnamed_addr #5 {
  %1 = tail call token @llvm.experimental.convergence.entry()
  %2 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %2, ptr @_ZL3mem.0, align 8, !tbaa !6
  %3 = call spir_func noundef i32 @_ZN2vu6__xtopEv() #9 [ "convergencectrl"(token %1) ]
  %4 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8
  br label %5

5:                                                ; preds = %9, %0
  %6 = phi i32 [ 0, %0 ], [ %16, %9 ]
  %7 = call token @llvm.experimental.convergence.loop() [ "convergencectrl"(token %1) ]
  %8 = icmp eq i32 %6, %3
  br i1 %8, label %17, label %9

9:                                                ; preds = %5
  %10 = add i32 %6, 100
  %11 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, i32 %10) [ "convergencectrl"(token %7) ]
  %12 = load <4 x float>, ptr addrspace(11) %11, align 4, !tbaa !8
  %13 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_Z4nestjDv4_f(i32 noundef %6, <4 x float> noundef nofpclass(nan inf) %12) #8 [ "convergencectrl"(token %7) ]
  %14 = add i32 %6, 200
  %15 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, i32 %14) [ "convergencectrl"(token %7) ]
  store <4 x float> %13, ptr addrspace(11) %15, align 4, !tbaa !8
  %16 = add i32 %6, 1
  br label %5, !llvm.loop !13

17:                                               ; preds = %5
  ret void
}

; Function Attrs: convergent nocallback nofree nosync nounwind willreturn memory(none)
declare token @llvm.experimental.convergence.loop() #0

; Function Attrs: convergent noinline norecurse nounwind
define void @two() local_unnamed_addr #5 {
  %1 = alloca %struct.V, align 4
  %2 = alloca <2 x float>, align 4
  %3 = tail call token @llvm.experimental.convergence.entry()
  %4 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, ptr @_ZL3mem.0, align 8, !tbaa !6
  %5 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, i32 1) [ "convergencectrl"(token %3) ]
  %6 = load <4 x float>, ptr addrspace(11) %5, align 4, !tbaa !8
  %7 = call reassoc nnan ninf nsz arcp afn spir_func noundef nofpclass(nan inf) <4 x float> @_Z4leafjDv4_f(i32 noundef 4, <4 x float> noundef nofpclass(nan inf) %6) #8 [ "convergencectrl"(token %3) ]
  %8 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %4, i32 2) [ "convergencectrl"(token %3) ]
  %9 = load <4 x float>, ptr addrspace(11) %8, align 4
  %10 = shufflevector <4 x float> %9, <4 x float> poison, <3 x i32> <i32 0, i32 1, i32 2>
  %11 = extractelement <4 x float> %9, i64 3
  %12 = call spir_func noundef i32 @_ZN2vu6__xtopEv() #9 [ "convergencectrl"(token %3) ]
  call void @llvm.lifetime.start.p0(ptr nonnull %1) #10
  store <4 x float> %7, ptr %1, align 4, !tbaa !8
  %13 = getelementptr inbounds nuw i8, ptr %1, i64 16
  store <3 x float> %10, ptr %13, align 4, !tbaa !8
  %14 = getelementptr inbounds nuw i8, ptr %1, i64 28
  store i32 %12, ptr %14, align 4, !tbaa !15
  %15 = getelementptr inbounds nuw i8, ptr %1, i64 32
  store float %11, ptr %15, align 4, !tbaa !16
  call void @llvm.lifetime.start.p0(ptr nonnull %2) #10
  call spir_func void @_Z6changeR1VjRDv2_f(ptr noalias noundef nonnull align 1 dereferenceable(36) %1, i32 noundef 3, ptr noalias noundef nonnull align 4 dereferenceable(8) %2) [ "convergencectrl"(token %3) ]
  %16 = load <4 x float>, ptr %1, align 4, !tbaa !8
  %17 = load i32, ptr %14, align 4, !tbaa !15
  call void @llvm.lifetime.end.p0(ptr nonnull %1) #10
  %18 = load <2 x float>, ptr %2, align 4, !tbaa !8
  call void @llvm.lifetime.end.p0(ptr nonnull %2) #10
  %19 = shufflevector <2 x float> %18, <2 x float> poison, <4 x i32> <i32 0, i32 1, i32 0, i32 1>
  %20 = fadd reassoc nnan ninf nsz arcp afn <4 x float> %19, %16
  %21 = load target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), ptr @_ZL3mem.0, align 8, !tbaa !6
  %22 = call noundef align 4 dereferenceable(16) ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %21, i32 %17) [ "convergencectrl"(token %3) ]
  store <4 x float> %20, ptr addrspace(11) %22, align 4, !tbaa !8
  ret void
}

; Function Attrs: nocallback nofree nosync nounwind willreturn memory(none)
declare target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32, i32, i32, i32, ptr) #6

; Function Attrs: convergent nocallback nofree nosync nounwind willreturn memory(none)
declare ptr addrspace(11) @llvm.spv.resource.getpointer.p11.tspirv.VulkanBuffer_a0v4f32_12_1t.i32(target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1), i32) #0

; Function Attrs: alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define internal spir_func void @_GLOBAL__sub_I_calls.hlsl() #7 {
  %1 = tail call target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) @llvm.spv.resource.handlefrombinding.tspirv.VulkanBuffer_a0v4f32_12_1t(i32 1, i32 0, i32 1, i32 0, ptr nonnull @.str)
  store target("spirv.VulkanBuffer", [0 x <4 x float>], 12, 1) %1, ptr @_ZL3mem.0, align 8, !tbaa !6
  ret void
}

attributes #0 = { convergent nocallback nofree nosync nounwind willreturn memory(none) }
attributes #1 = { convergent "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #2 = { convergent mustprogress nofree noinline norecurse nosync nounwind willreturn memory(read, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #3 = { nocallback nofree nosync nounwind willreturn memory(argmem: readwrite) }
attributes #4 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(argmem: readwrite) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #5 = { convergent noinline norecurse nounwind "hlsl.numthreads"="1,1,1" "hlsl.shader"="compute" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #6 = { nocallback nofree nosync nounwind willreturn memory(none) }
attributes #7 = { alwaysinline convergent mustprogress nofree norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }
attributes #8 = { convergent }
attributes #9 = { convergent nounwind }
attributes #10 = { nounwind }


!0 = !{!"clang"}
!1 = !{!2, !3, i64 0}
!2 = !{!"__libc_errno", !3, i64 0}
!3 = !{!"int", !4, i64 0}
!4 = !{!"omnipotent char", !5, i64 0}
!5 = !{!"Simple C++ TBAA"}
!6 = !{!7, !4, i64 0}
!7 = !{!"_ZTSN4hlsl18RWStructuredBufferIDv4_fEE", !4, i64 0, !4, i64 8}
!8 = !{!4, !4, i64 0}
!9 = !{!10, !11, i64 32}
!10 = !{!"_ZTS1V", !4, i64 0, !4, i64 16, !3, i64 28, !11, i64 32}
!11 = !{!"float", !4, i64 0}
!12 = !{!10, !3, i64 28}
!13 = distinct !{!13, !14}
!14 = !{!"llvm.loop.mustprogress"}
!15 = !{!3, !3, i64 0}
!16 = !{!11, !11, i64 0}
