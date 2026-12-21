// RUN: %clang_cc1 -triple mips64el-unknown-linux-gnuabin32 -target-cpu r5900 \
// RUN:   -target-feature +vu0 -emit-llvm -o - %s | FileCheck %s

// 'C' is a VU0 vector float register of the R5900 ($vf1-$vf31), as in the
// ps2dev GCC port.

typedef float v4sf __attribute__((vector_size(16)));

// CHECK-LABEL: @cross
// CHECK: call <4 x float> asm "vopmula.xyz $$ACC, $1, $2\0Avopmsub.xyz $0, $2, $1", "=C,C,C,~{$vu0acc}{{.*}}"(<4 x float> %{{.*}}, <4 x float> %{{.*}})
v4sf cross(v4sf a, v4sf b) {
  v4sf r;
  __asm__("vopmula.xyz $ACC, %1, %2\n"
          "vopmsub.xyz %0, %2, %1"
          : "=C"(r) : "C"(a), "C"(b) : "$vu0acc");
  return r;
}
