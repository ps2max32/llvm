# llvm-objdump prints a target only for branches and calls: the last
# immediate of other instructions is not an address.
# RUN: llvm-mc %s -triple=mips64el-unknown-linux -mcpu=r5900 -filetype=obj -o %t.o
# RUN: llvm-objdump -d --no-show-raw-insn %t.o | FileCheck %s

# CHECK:      <foo>:
# CHECK-NEXT: mfpc $2, 0x1{{$}}
# CHECK-NEXT: mtps $3, 0x0{{$}}
# CHECK-NEXT: sync.p{{$}}
# CHECK-NEXT: nop{{$}}
# CHECK-NEXT: addiu $2, $2, 0x10{{$}}
# CHECK-NEXT: sll $2, $3, 0x4{{$}}
# CHECK-NEXT: beqz $2, 0x0 <foo>
# CHECK-NEXT: nop{{$}}
# CHECK-NEXT: j 0x0 <foo>
# CHECK-NEXT: nop{{$}}
        .set noreorder
foo:
        mfpc $2, 1
        mtps $3, 0
        sync.p
        nop
        addiu $2, $2, 16
        sll $2, $3, 4
        beqz $2, foo
        nop
        j foo
        nop
