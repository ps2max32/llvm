# VU entry functions: the contract between a frontend and the VU target

A frontend (clang's HLSL through `VUHLSLAdapter`, or a
SPIR-V translator) describes a micro program as one **entry function** and a
few **globals**. `VUEntryLowering` turns it into a micro program: it lays out VU
data memory, builds the loop over the items of a batch, and writes the layout
for the EE as a C header into section `.vu.header`
(`llvm-objcopy --dump-section .vu.header=<file>.h`). `VULowerMemory` then turns
the loads and stores into quadword accesses.

The pass runs at the start of the optimization pipeline (`opt`, clang) and
again in `llc` (it does nothing for an entry that is already lowered).

## The entry function

```llvm
define void @lvl2() #0 { ... }
attributes #0 = { "vu-entry"="compute" }
```

* `"vu-entry"="compute"`: a VU0 or VU1 program. Over items, the code is for one
  item if it calls `llvm.vu.item.index`; otherwise it runs once per batch and
  loops over the items itself (`llvm.vu.item.count`). Over VU memory it is the
  whole program. The program around a vertex shader, with its double buffer,
  contexts and GIF packets, is one over VU memory: maxsdk's `tools/vushell.py`
  writes it in HLSL (maxsdk's docs/hlsl.md has its layout).
* Calls are inlined, except of `noinline` functions (see Functions). The
  entry function takes no arguments and returns `void`.

Other attributes:

| Attribute | Meaning | Default |
|---|---|---|
| `"target-cpu"` | `vu0` or `vu1` | `vu1` |
| `"vu-spill-qw"` | quadwords at the top of data memory for spilled registers | 0 |
| `"vu-header-prefix"` | prefix of the header's macro names | `VU_` |

## Functions

A function with `noinline` (HLSL: `__attribute__((noinline))`; clang marks the
others `alwaysinline`) stays one, called with BAL and left with JR. All programs
of the module share it. The call costs its two words, the return's two, and what
the function's own registers and the optimizer's view across it cost: use it
for code that is large, or that several programs need.

* Arguments and results are in registers: integers from VI2 up, floats and
  vectors from VF1 up, a matrix as its vectors. A struct, `inout` or `out`
  parameter (a pointer in clang's code) becomes values in and results out. More
  than the registers hold is an error.
* The return address is in VI15. A function that calls another keeps it in a
  free register, or spills it.
* A function is compiled before its callers, which keep their values in the
  registers that it and what it calls do not use. What does not fit is spilled:
  the caller's spills are under those of the function, so `vu-spill-qw` is for
  the deepest chain of calls.
* There is no stack: a function that calls itself, also through another, is an
  error.
* It may use VU memory, the constant tables and uniforms that are at a fixed
  place. Statics, the items of a batch and the uniforms that a program places
  itself (`llvm.vu.uniforms.at`) are an error: pass their values as arguments.
* The clipping flags are the same before and after a call; a test after it is
  4 cycles from a CLIP in the function.
* With a function in it, a module with one program starts with a jump too;
  `ENTRY` stays 0.

## Pointers and memory

Pointers in every address space are 16-bit byte addresses of VU data memory.
Loads and stores must be by quadwords: every variable part of an address is a
multiple of 16 bytes, so `getelementptr <4 x float>, ptr %p, i16 %i` is fine
and an array of `float` indexed at run time is not. Within a quadword, a
constant offset selects the fields: `float`, `<2 x float>`, `<3 x float>`,
`i32` and vectors of them, and `i16` (the low half of a field, ILW/ISW).

## Globals, by address space

| AS | Kind | Metadata | Becomes |
|---|---|---|---|
| 1 | uniform | `!vu.uniform !{i32 <byte offset>}` | a fixed place in the uniforms; read only |
| 4 | items | `[0 x T]`, `sizeof(T)` a multiple of 16 | the items of a compute batch; with `!vu.memory !{}` VU data memory itself, from quadword 0 (T a quadword) |
| 5 | private | `!vu.carry !{}` keeps the value from item to item | a register (an alloca, promoted) |
| 6 | constant table | `[n x <4 x i32>]`, with an initializer | quadwords under the spills, which the EE writes from the header's `CONST` |

A private global without `!vu.carry` starts each item with its initializer.

## Intrinsics

| Intrinsic | Value |
|---|---|
| `i16 @llvm.vu.item.index()` | the index of the item in the batch |
| `i16 @llvm.vu.item.count()` | the number of items in the batch |
| `void @llvm.vu.yield()` | the end of a run (E bit); MSCNT continues after it with the registers kept |
| `void @llvm.vu.clip(<4 x float> v, <4 x float> w)` | CLIPw.xyz: judges x, y, z of `v` against ±\|w.w\|; the clipping flags keep the last four judgements (six bits each, the last in bits 0-5) |
| `i16 @llvm.vu.fcand(i32 immarg mask)` | FCAND: 1 when the clipping flags and `mask` (24 bits) have a bit in common, else 0 |
| `i16 @llvm.vu.fcor(i32 immarg mask)` | FCOR: 1 when the clipping flags and `mask` together have all 24 bits set, else 0 |
| `i16 @llvm.vu.fcget()` | FCGET: the last two judgements, 12 bits |
| `i16 @llvm.vu.xtop()`, `@llvm.vu.xitop()` | the quadword address of the buffer that the VIF filled (TOP, VU1), and ITOP |
| `void @llvm.vu.xgkick(i16 at)` | starts the GIF packet at quadword `at` (VU1) |
| `void @llvm.vu.uniforms.at(i16 at)` | in a compute program over VU memory, once, at its start: the uniforms are from quadword `at` (made of ITOP and constants), not from 0 |

The clipping flags are inaccessible memory to the IR: the calls keep their
order. A test sees a CLIP 4 cycles after it (no interlock; the compiler keeps
the distance).

## Layouts

**Compute program**, from quadword 0:

```
0          the item count (field x)
1 ...      uniforms
SIZE ...   the items, ITEM_QW quadwords each (sent and read back in place)
```

**Compute program over VU memory** (items with `!vu.memory`): the uniforms are
from quadword 0, or from `llvm.vu.uniforms.at`, and the rest is the program's,
which does its own buffers (XTOP), packets (XGKICK) and batches. There is no
item count: the item intrinsics are an error. The uniforms are read at the
start of the program, not after a yield, and the program does not write them
through the memory. A module may have several of these programs. They have one
layout of uniforms and constant tables; the code starts with a jump to each,
and `VU_<NAME>_ENTRY` of program k is 2 k. The memory may have views, globals
with `!vu.memory !{i32 k}`, k > 0, at the same addresses: the program promises
that two views have no quadword in common, so their loads and stores get alias
scopes. A global without a k may alias all.

## The header

The macros have the prefix `VU_` and the entry's name in upper case
(`VU_NOISE_...`): `N <items> SIZE ENTRY ITEM_QW FORMAT DBUF`, the ones maxsdk's
`MX_VU_KERNEL` reads; over VU memory only `ENTRY`, `DATA_AT` (the first quadword
after the uniforms) and, when the program places its uniforms, `UNI_QW`. Then
the quadword of each uniform (`<uniform>`: in data memory, or from where the
program places them; with its field in a comment if it does not start a
quadword), of the constant tables (`CONST_AT CONST_QW CONST`), and `SPILL_QW`.

## Spills

Spilled registers live in the top `vu-spill-qw` quadwords of data memory
(1023 down on VU1, 255 down on VU0). With none reserved, a program that needs
spills is an error that says how many it needs.

## HLSL (VUHLSLAdapter)

clang compiles HLSL for SPIR-V, whose output already has this shape; the
adapter (also at the start of the `opt` pipeline, and in `llc`) makes it a VU
module:

```
clang -cc1 -triple spirv-unknown-vulkan1.3-library -x hlsl -emit-llvm -O2 -finclude-default-header x.hlsl
opt -mtriple=vu -O2 -vu-cpu=vu0|vu1 [-vu-spill-qw=N] [-vu-header-prefix=P]
llc -mtriple=vu -mcpu=vu0|vu1 -O3 -filetype=obj
```

| clang's SPIR-V output | VU entry function |
|---|---|
| `"hlsl.shader"="compute"` | `"vu-entry"` |
| cbuffer members (address space 12, `!hlsl.cbs`, the layout struct) | uniforms at the layout's offsets, the cbuffers one after the other, each from a quadword |
| the structured buffer (`resource.getpointer`, `getdimensions.x`) | the items; `llvm.vu.item.count`; in register space 1 (vu.hlsli: `VU_MEMORY`, `VU_MEMORY_VIEW`) the items with `!vu.memory`, register k the view k |
| `SV_DispatchThreadID` (`spv.thread.id` 0) | `llvm.vu.item.index` |
| a static (10) that is written | a private global with `!vu.carry` |
| calls to a declared `vu::__<name>` (vu.hlsli: `__clip`, `__fcand`, `__fcor`, `__fcget`, `__xtop`, `__xitop`, `__xgkick`, `__yield`, `__uniforms_at`), after inlining into the entry | `llvm.vu.<name>` |
| `vu::__viewport(p, scale, move)` | `p * scale + p.wwww * move`, for a `p` that is a sum of uniform vectors times scalars, as `mul(m, v)` is, applied to the uniform vectors: once, not per vertex |
| `vu::__any_w(v)`, `vu::__small(v)` | `v` with a poison w; `v`, with its conversions to float signed |
| `"hlsl.shader"="vertex"` | a function that a compute program calls; its own entry, inputs (7) and outputs (8) go away. A module with only a vertex shader is an error |
| `llvm.spv.*` math, `llvm.matrix.multiply`, `llvm.matrix.transpose` | generic IR |
| convergence tokens | removed |

After the entry lowering, `VUNarrowInt` does scalar integer operations wider
than 16 bits in 16 bits (the VI registers), and `VULowerMemory` makes the
loads and stores quadword accesses.

