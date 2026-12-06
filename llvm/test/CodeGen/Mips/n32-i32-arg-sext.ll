; RUN: llc -mtriple=mips64el -mcpu=mips64r2 -target-abi n32 -relocation-model=static < %s | FileCheck %s
; RUN: llc -mtriple=mips64el -mcpu=r5900 -target-abi n32 -relocation-model=static < %s | FileCheck %s

; The N32/N64 psABI passes and returns a 32-bit value sign-extended in its
; 64-bit register, a pointer too (it has no signext attribute). A pointer
; truncated from an i64 must not go to the callee with the i64's upper bits:
; hand-written callees such as memcpy compare it as a 64-bit value.

declare { i64 } @alloc(i32 signext)
declare void @use(ptr, i32 signext)
declare void @use_i32(i32)

; {ptr, count} returned in one i64: the pointer is its low half.
define void @from_pair(i32 signext %n) {
; CHECK-LABEL: from_pair:
; CHECK:       jal alloc
; CHECK-DAG:   sll $4, $2, 0
; CHECK-DAG:   {{jal?}} use
  %r = call { i64 } @alloc(i32 signext %n)
  %v = extractvalue { i64 } %r, 0
  %lo = trunc i64 %v to i32
  %p = inttoptr i32 %lo to ptr
  %hi64 = lshr i64 %v, 32
  %hi = trunc i64 %hi64 to i32
  tail call void @use(ptr %p, i32 signext %hi)
  ret void
}

define void @from_i64(i64 %x) {
; CHECK-LABEL: from_i64:
; CHECK-DAG:   sll $4, $4, 0
; CHECK-DAG:   {{jal?}} use
  %t = trunc i64 %x to i32
  %p = inttoptr i32 %t to ptr
  tail call void @use(ptr %p, i32 signext 0)
  ret void
}

; An i32 without signext is sign-extended too.
define void @i32_from_i64(i64 %x) {
; CHECK-LABEL: i32_from_i64:
; CHECK-DAG:   sll $4, $4, 0
; CHECK-DAG:   {{jal?}} use_i32
  %t = trunc i64 %x to i32
  tail call void @use_i32(i32 %t)
  ret void
}

define ptr @ret_from_i64(i64 %x) {
; CHECK-LABEL: ret_from_i64:
; CHECK:       jr $ra
; CHECK-NEXT:  sll $2, $4, 0
  %t = trunc i64 %x to i32
  %p = inttoptr i32 %t to ptr
  ret ptr %p
}

@g = external global i32

; No extra instruction for the address of a symbol: LUI and ADDIU sign
; extend already.
define void @symbol() {
; CHECK-LABEL: symbol:
; CHECK-NOT:   sll
; CHECK:       lui $[[HI:[0-9]+]], %hi(g)
; CHECK-NOT:   sll
; CHECK:       addiu $4, $[[HI]], %lo(g)
; CHECK-NOT:   sll
; CHECK:       .end symbol
  tail call void @use(ptr @g, i32 signext 0)
  ret void
}
