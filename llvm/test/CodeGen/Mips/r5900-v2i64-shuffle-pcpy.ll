; RUN: llc -mtriple=mips64el -mcpu=r5900 -target-abi n32 -relocation-model=static \
; RUN:   -O2 -verify-machineinstrs < %s | FileCheck %s

; A shuffle of the doublewords of two 128-bit vectors, used as an MMI vector,
; is PCPYLD (<0,2>) or PCPYUD (<1,3>) of them. v2i64 is not a legal type: left
; to the type legalizer, each vector became two LDs and DSRL32, PEXTLW and
; PCPYLD to build it again.

; CHECK-LABEL: lo_hi:
; CHECK-NOT:   pextlw
; CHECK-DAG:   lq [[A:\$[0-9]+]], 0(
; CHECK-DAG:   lq [[B:\$[0-9]+]], 0(
; CHECK-DAG:   pcpyld [[L:\$[0-9]+]], [[B]], [[A]]
; CHECK-DAG:   pcpyud [[U:\$[0-9]+]], [[A]], [[B]]
; CHECK-DAG:   paddb {{\$[0-9]+}}, [[L]], [[U]]
; CHECK-DAG:   psubb {{\$[0-9]+}}, [[L]], [[U]]
; CHECK-NOT:   pextlw
; CHECK:       .end lo_hi
define void @lo_hi(ptr %d, ptr %p, ptr %q) {
  %a = load <2 x i64>, ptr %p, align 16
  %b = load <2 x i64>, ptr %q, align 16
  %l = shufflevector <2 x i64> %a, <2 x i64> %b, <2 x i32> <i32 0, i32 2>
  %u = shufflevector <2 x i64> %a, <2 x i64> %b, <2 x i32> <i32 1, i32 3>
  %lv = bitcast <2 x i64> %l to <16 x i8>
  %uv = bitcast <2 x i64> %u to <16 x i8>
  %x = add <16 x i8> %lv, %uv
  %y = sub <16 x i8> %lv, %uv
  store <16 x i8> %x, ptr %d, align 16
  %d1 = getelementptr inbounds i8, ptr %d, i32 16
  store <16 x i8> %y, ptr %d1, align 16
  ret void
}

; The other order of the operands: <2,0> and <3,1>.
; CHECK-LABEL: swapped:
; CHECK-NOT:   pextlw
; CHECK-DAG:   lq [[A:\$[0-9]+]], 0(
; CHECK-DAG:   lq [[B:\$[0-9]+]], 0(
; CHECK-DAG:   pcpyld {{\$[0-9]+}}, [[A]], [[B]]
; CHECK-DAG:   pcpyud {{\$[0-9]+}}, [[B]], [[A]]
; CHECK-NOT:   pextlw
; CHECK:       .end swapped
define void @swapped(ptr %d, ptr %p, ptr %q) {
  %a = load <2 x i64>, ptr %p, align 16
  %b = load <2 x i64>, ptr %q, align 16
  %l = shufflevector <2 x i64> %a, <2 x i64> %b, <2 x i32> <i32 2, i32 0>
  %u = shufflevector <2 x i64> %a, <2 x i64> %b, <2 x i32> <i32 3, i32 1>
  %lv = bitcast <2 x i64> %l to <4 x i32>
  %uv = bitcast <2 x i64> %u to <4 x i32>
  %x = add <4 x i32> %lv, %uv
  store <4 x i32> %x, ptr %d, align 16
  ret void
}
