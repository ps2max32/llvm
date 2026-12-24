; RUN: llc -mtriple=vu -mcpu=vu1 -O3 < %s | FileCheck %s

; A 32-bit store of a value whose high half is known to be 0 is an ISW, which
; writes 0 there. Any other is the 16-bit value sign-extended (MFIR).

target datalayout = "e-m:e-p:16:16-i32:32-i64:64-f32:32-v128:128-n16"
target triple = "vu"

; CHECK-LABEL: bit15:
; CHECK: ilw.w [[W:vi[0-9]+]], 5(vi0)
; CHECK: iand [[W]], [[W]],
; CHECK-NOT: mfir
; CHECK: isw.w [[W]], 9(vi0)
define void @bit15() {
  %w = load i32, ptr inttoptr (i16 92 to ptr), align 4
  %adc = and i32 %w, 32768
  store i32 %adc, ptr inttoptr (i16 156 to ptr), align 4
  ret void
}

; CHECK-LABEL: any:
; CHECK: mfir.w
; CHECK: sq.w
define void @any() {
  %w = load i32, ptr inttoptr (i16 92 to ptr), align 4
  %inc = add i32 %w, 7
  store i32 %inc, ptr inttoptr (i16 156 to ptr), align 4
  ret void
}
