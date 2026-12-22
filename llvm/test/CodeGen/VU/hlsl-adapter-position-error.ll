; RUN: not opt -mtriple=vu -passes=vu-hlsl-adapter -S < %s 2>&1 | FileCheck %s

; The GS has one colour and one texture.
; CHECK: error: {{.*}}output TEXCOORD1: a program with SV_Position writes COLOR0 and TEXCOORD0 beside it, floats
;   clang -cc1 -triple spirv-unknown-vulkan1.3-vertex -hlsl-entry svs -x hlsl
;     -emit-llvm -O2 -finclude-default-header -discard-value-names of
;   struct Out { float4 pos : SV_Position; float2 uv : TEXCOORD1; };
;   [shader("vertex")]
;   Out svs(float4 p : POSITION) { Out o; o.pos = p; o.uv = p.xy; return o; }

target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-vertex"

@POSITION0 = external hidden thread_local local_unnamed_addr addrspace(7) externally_initialized constant <4 x float>, !spirv.Decorations !0
@SV_Position = external hidden thread_local local_unnamed_addr addrspace(8) global <4 x float>, !spirv.Decorations !2
@TEXCOORD1 = external hidden thread_local local_unnamed_addr addrspace(8) global <2 x float>, !spirv.Decorations !0

; Function Attrs: mustprogress nofree noinline norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none)
define void @svs() local_unnamed_addr #0 {
  %1 = load <4 x float>, ptr addrspace(7) @POSITION0, align 4
  %2 = shufflevector <4 x float> %1, <4 x float> poison, <2 x i32> <i32 0, i32 1>
  store <4 x float> %1, ptr addrspace(8) @SV_Position, align 4
  store <2 x float> %2, ptr addrspace(8) @TEXCOORD1, align 4
  ret void
}

attributes #0 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "hlsl.shader"="vertex" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }

!llvm.errno.tbaa = !{!5}

!0 = !{!1}
!1 = !{i32 30, i32 0}
!2 = !{!3}
!3 = !{i32 11, i32 0}
!5 = !{!6, !7, i64 0}
!6 = !{!"__libc_errno", !7, i64 0}
!7 = !{!"int", !8, i64 0}
!8 = !{!"omnipotent char", !9, i64 0}
!9 = !{!"Simple C++ TBAA"}
