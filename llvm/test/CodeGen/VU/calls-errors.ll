; RUN: split-file %s %t
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/self.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=SELF
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/mutual.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=SELF
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/static.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=STATIC
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/items.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=ITEMS
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/uniforms.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=UNIFORMS
; RUN: not opt -mtriple=vu -O2 -vu-cpu=vu1 %t/type.ll -o /dev/null 2>&1 | FileCheck %s --check-prefix=TYPE

; What a function that stays one (noinline) cannot do. The VU has no stack, and
; what is in a register or at a place of the caller's is not known to it.

; SELF:     error: {{.*}} in function f {{.*}}: VU: a function cannot call itself
; STATIC:   error: {{.*}} in function f {{.*}}: VU: a function that is called cannot use the static sum: pass it as an argument
; ITEMS:    error: {{.*}} in function f {{.*}}: VU: a function that is called has no items: pass them as arguments
; UNIFORMS: error: {{.*}} in function f {{.*}}: VU: a function that is called cannot use the uniforms, which the program places: pass them as arguments
; TYPE:     error: {{.*}} in function f {{.*}}: VU: the arguments and results of a function that is called are floats, integers, vectors and structs of them

;--- self.ll
@mem = external addrspace(4) global [0 x <4 x float>], !vu.memory !{}
define internal i32 @f(i32 %i) noinline {
  %c = icmp ugt i32 %i, 3
  br i1 %c, label %a, label %b
a:
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %i
  store <4 x float> zeroinitializer, ptr addrspace(4) %p
  %j = sub i32 %i, 1
  %r = call i32 @f(i32 %j)
  %s = call i32 @f(i32 %r)
  ret i32 %s
b:
  ret i32 %i
}
define void @main() "vu-entry"="compute" {
  %r = call i32 @f(i32 9)
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %r
  store <4 x float> zeroinitializer, ptr addrspace(4) %p
  ret void
}

;--- mutual.ll
@mem = external addrspace(4) global [0 x <4 x float>], !vu.memory !{}
define internal void @f(i32 %i) noinline {
  %c = icmp ugt i32 %i, 3
  br i1 %c, label %a, label %b
a:
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %i
  store <4 x float> zeroinitializer, ptr addrspace(4) %p
  %j = sub i32 %i, 1
  call void @g(i32 %j)
  ret void
b:
  ret void
}
define internal void @g(i32 %i) noinline {
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %i
  store <4 x float> splat (float 1.0), ptr addrspace(4) %p
  %j = sub i32 %i, 1
  call void @f(i32 %j)
  ret void
}
define void @main() "vu-entry"="compute" {
  call void @f(i32 9)
  ret void
}

;--- static.ll
@mem = external addrspace(4) global [0 x <4 x float>], !vu.memory !{}
@sum = internal addrspace(5) global <4 x float> zeroinitializer, !vu.carry !{}
define internal void @f(i32 %i) noinline {
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %i
  %v = load <4 x float>, ptr addrspace(4) %p
  %o = load <4 x float>, ptr addrspace(5) @sum
  %s = fadd <4 x float> %o, %v
  store <4 x float> %s, ptr addrspace(5) @sum
  ret void
}
define void @main() "vu-entry"="compute" {
  call void @f(i32 1)
  call void @f(i32 2)
  %s = load <4 x float>, ptr addrspace(5) @sum
  store <4 x float> %s, ptr addrspace(4) @mem
  ret void
}

;--- items.ll
@items = external addrspace(4) global [0 x <4 x float>]
declare i16 @llvm.vu.item.index()
define internal <4 x float> @f() noinline {
  %i = call i16 @llvm.vu.item.index()
  %p = getelementptr <4 x float>, ptr addrspace(4) @items, i16 %i
  %v = load <4 x float>, ptr addrspace(4) %p
  %s = fadd <4 x float> %v, %v
  ret <4 x float> %s
}
define void @main() "vu-entry"="compute" {
  %i = call i16 @llvm.vu.item.index()
  %p = getelementptr <4 x float>, ptr addrspace(4) @items, i16 %i
  %v = call <4 x float> @f()
  store <4 x float> %v, ptr addrspace(4) %p
  ret void
}

;--- uniforms.ll
@mem = external addrspace(4) global [0 x <4 x float>], !vu.memory !{}
@scale = external addrspace(1) global <4 x float>, !vu.uniform !{i32 0}
declare i16 @llvm.vu.xitop()
declare void @llvm.vu.uniforms.at(i16)
define internal <4 x float> @f(<4 x float> %v) noinline {
  %s = load <4 x float>, ptr addrspace(1) @scale
  %r = fmul <4 x float> %v, %s
  ret <4 x float> %r
}
define void @main() "vu-entry"="compute" {
  %t = call i16 @llvm.vu.xitop()
  call void @llvm.vu.uniforms.at(i16 %t)
  %v = load <4 x float>, ptr addrspace(4) @mem
  %r = call <4 x float> @f(<4 x float> %v)
  %q = call <4 x float> @f(<4 x float> %r)
  store <4 x float> %q, ptr addrspace(4) @mem
  ret void
}

;--- type.ll
@mem = external addrspace(4) global [0 x <4 x float>], !vu.memory !{}
define internal i64 @f(i64 %v) noinline {
  %r = add i64 %v, 1
  ret i64 %r
}
define void @main() "vu-entry"="compute" {
  %r = call i64 @f(i64 9)
  %t = trunc i64 %r to i32
  %p = getelementptr <4 x float>, ptr addrspace(4) @mem, i32 %t
  store <4 x float> zeroinitializer, ptr addrspace(4) %p
  ret void
}
