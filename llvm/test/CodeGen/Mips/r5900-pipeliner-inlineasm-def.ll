; RUN: llc -mtriple=mips64el -mcpu=r5900 -target-abi n32 -relocation-model=static \
; RUN:   -O2 -verify-machineinstrs < %s | FileCheck %s

; The pipeliner's MVE expander must give the result of an inline asm a phi
; between kernel iterations. It took the defs from defs(), which is empty for
; an INLINEASM, so the SQ of the previous iteration's result read $noreg and
; the emitter failed ("Unsupported instruction").

; The pipelined loop (the one without prefetches): the prolog's result is
; stored by the kernel's first SQ, each kernel QFSRV's result by the next SQ.
; CHECK-LABEL: f:
; CHECK:       # %loop.noprefetch
; CHECK:       qfsrv [[P:\$[0-9]+]],
; CHECK:       Inner Loop Header
; CHECK-NOT:   {{^}}.LBB
; CHECK:       sq [[P]], 0(
; CHECK-NOT:   {{^}}.LBB
; CHECK:       qfsrv [[K:\$[0-9]+]],
; CHECK-NOT:   {{^}}.LBB
; CHECK:       sq [[K]], 0(
; CHECK:       bgtz

define void @f(ptr %d, ptr %s, i32 signext %n) #0 {
entry:
  %c = icmp sgt i32 %n, 0
  br i1 %c, label %loop, label %exit

exit:
  ret void

loop:
  %i = phi i32 [ %i1, %loop ], [ 0, %entry ]
  %i1 = add nuw nsw i32 %i, 1
  %ph = getelementptr inbounds [16 x i8], ptr %s, i32 %i1
  %hi = load <16 x i8>, ptr %ph, align 16
  %pl = getelementptr inbounds [16 x i8], ptr %s, i32 %i
  %lo = load <16 x i8>, ptr %pl, align 16
  %r = tail call <16 x i8> asm sideeffect "qfsrv $0, $1, $0", "=r,r,0,~{$1}"(<16 x i8> %hi, <16 x i8> %lo)
  %pd = getelementptr inbounds [16 x i8], ptr %d, i32 %i
  store <16 x i8> %r, ptr %pd, align 16
  %e = icmp eq i32 %i1, %n
  br i1 %e, label %exit, label %loop
}

attributes #0 = { nounwind "target-cpu"="r5900" "target-features"="+noabicalls,+r5900,+single-float" }
