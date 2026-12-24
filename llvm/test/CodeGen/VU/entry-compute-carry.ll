; RUN: opt -mtriple=vu -passes=vu-entry-lowering -S < %s | FileCheck %s

; Private globals: @prev keeps its value from item to item (!vu.carry), from
; its initializer at the start of the program; @tmp starts each item with its
; initializer.

@x = external addrspace(4) global [0 x <4 x float>]
@prev = internal addrspace(5) global <4 x float> zeroinitializer, !vu.carry !0
@tmp = internal addrspace(5) global <4 x float> splat (float 1.0)

; CHECK-LABEL: define void @carry(
; CHECK:       vu.item:
; CHECK-NEXT:    [[I:%.*]] = phi i16 [ 0, %vu.entry ], [ {{%.*}}, %vu.item ]
; CHECK-NEXT:    [[PREV:%.*]] = phi <4 x float> [ zeroinitializer, %vu.entry ], [ [[V:%.*]], %vu.item ]
; CHECK-NOT:     phi
; CHECK:         [[V]] = load <4 x float>
; CHECK:         [[S:%.*]] = fadd <4 x float> [[V]], [[PREV]]
; CHECK:         fmul <4 x float> [[S]], splat (float 1.000000e+00)
define void @carry() "vu-entry"="compute" {
  %i = call i16 @llvm.vu.item.index()
  %p = getelementptr [0 x <4 x float>], ptr addrspace(4) @x, i16 0, i16 %i
  %v = load <4 x float>, ptr addrspace(4) %p
  %q = load <4 x float>, ptr addrspace(5) @prev
  store <4 x float> %v, ptr addrspace(5) @prev
  %s = fadd <4 x float> %v, %q
  %t = load <4 x float>, ptr addrspace(5) @tmp
  %r = fmul <4 x float> %s, %t
  store <4 x float> %r, ptr addrspace(5) @tmp
  store <4 x float> %r, ptr addrspace(4) %p
  ret void
}

declare i16 @llvm.vu.item.index()
!0 = !{}
