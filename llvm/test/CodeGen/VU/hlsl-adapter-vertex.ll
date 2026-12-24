; RUN: not opt -mtriple=vu -passes=vu-hlsl-adapter -S < %s 2>&1 | FileCheck %s

; A vertex shader alone is not a VU program (maxsdk's tools/vushell.py writes
; the one around it).
; CHECK: error: {{.*}}a vertex shader is a function that a compute shader over VU memory calls for each vertex: the module has none
;   clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2
;     -finclude-default-header -discard-value-names of
;   struct In { float4 pos : POSITION; };
;   struct Out { int4 xyz2 : GIF_XYZ2; };
;   [shader("vertex")] Out vs(In v) { Out o; o.xyz2 = int4(v.pos); return o; }
target datalayout = "e-ve-i64:64-n8:16:32:64-G10"
target triple = "spirv-unknown-vulkan1.3-library"

@POSITION0 = external hidden thread_local local_unnamed_addr addrspace(7) externally_initialized constant <4 x float>, !spirv.Decorations !0
@GIF_XYZ2 = external hidden thread_local local_unnamed_addr addrspace(8) global <4 x i32>, !spirv.Decorations !0

define void @vs() local_unnamed_addr #0 {
  %1 = load <4 x float>, ptr addrspace(7) @POSITION0, align 4
  %2 = fptosi <4 x float> %1 to <4 x i32>
  store <4 x i32> %2, ptr addrspace(8) @GIF_XYZ2, align 4
  ret void
}

attributes #0 = { mustprogress nofree noinline norecurse nosync nounwind willreturn memory(write, argmem: none, inaccessiblemem: none, target_mem: none) "hlsl.shader"="vertex" "no-signed-zeros-fp-math"="true" "no-trapping-math"="true" "stack-protector-buffer-size"="8" }

!llvm.errno.tbaa = !{!3}

!0 = !{!1}
!1 = !{i32 30, i32 0}
!2 = !{!"clang version 24.0.0git (https://github.com/ps2max32/llvm 86356347e2871ac983fe2f59b414d9fa8041464d)"}
!3 = !{!4, !5, i64 0}
!4 = !{!"__libc_errno", !5, i64 0}
!5 = !{!"int", !6, i64 0}
!6 = !{!"omnipotent char", !7, i64 0}
!7 = !{!"Simple C++ TBAA"}
