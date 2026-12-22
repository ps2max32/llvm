// RUN: %clang_cc1 -triple mips64el -target-cpu r5900 -target-feature +vu0 -fsyntax-only -verify %s
// RUN: %clang_cc1 -triple mips64el -target-cpu r5900 -fsyntax-only -verify=novu0 %s

// expected-no-diagnostics

typedef float v4sf __attribute__((vector_size(16)));

// 'C', a VU0 vector float register, needs VU0.
void test_C(v4sf p) {
  v4sf result;
  __asm__("" : "=C"(result) : "C"(p)); // novu0-error{{invalid output constraint '=C' in asm}}
}

// The accumulators and the VU0 Q register are names of a clobber list.
void test_clobbers(void) {
  __asm__("" ::: "$vu0acc", "$vu0q", "$fpuacc");
}
