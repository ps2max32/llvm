; RUN: llc -mtriple=vu -mcpu=vu1 -verify-machineinstrs < %s | FileCheck %s
; RUN: llc -mtriple=vu -mcpu=vu1 -vu-schedule=1 -verify-machineinstrs < %s \
; RUN:   | FileCheck %s --check-prefix=FIRST
; RUN: llc -mtriple=vu -mcpu=vu1 -vu-schedules=1 -verify-machineinstrs < %s \
; RUN:   | FileCheck %s --check-prefix=FIRST

; The module is compiled with several settings of the pipeliner, and each
; function keeps the one with the shortest loop in the end. At the least
; initiation interval this loop needs copies of its pointers and takes 7
; words. At a larger one it needs none and takes 6.

declare i16 @llvm.vu.xtop()

; CHECK-LABEL: loop:
; CHECK:       [[LOOP:.LBB0_[0-9]+]]: ; %loop
; CHECK-NOT:     iaddiu
; CHECK:         ibne {{.*}}, [[LOOP]]
; CHECK-NEXT:    sq.xyzw
; FIRST-LABEL: loop:
; FIRST:       [[LOOP:.LBB0_2]]: ; %loop
; FIRST:         iaddiu vi{{[0-9]+}}, vi{{[0-9]+}}, 0
; FIRST-NEXT:    iaddiu vi{{[0-9]+}}, vi{{[0-9]+}}, 0
; FIRST:         ibne {{.*}}, [[LOOP]]

define void @loop() {
entry:
  %top = call i16 @llvm.vu.xtop()
  %b = shl i16 %top, 4
  %base = inttoptr i16 %b to ptr
  br label %loop
loop:
  %i = phi i16 [ 0, %entry ], [ %i.next, %loop ]
  %pi = getelementptr <4 x float>, ptr %base, i16 %i
  %po = getelementptr <4 x float>, ptr %pi, i16 100
  %x = load <4 x float>, ptr %pi
  %y = fadd <4 x float> %x, %x
  store <4 x float> %y, ptr %po
  %i.next = add i16 %i, 1
  %c = icmp eq i16 %i.next, 64
  br i1 %c, label %done, label %loop
done:
  ret void
}
