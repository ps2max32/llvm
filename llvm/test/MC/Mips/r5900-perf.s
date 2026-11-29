# R5900 performance counter moves (COP0 register 25): PCR0/PCR1 and PCCR.
# RUN: llvm-mc %s -triple=mips64el-unknown-linux -mcpu=r5900 -show-encoding \
# RUN:   | FileCheck %s
# RUN: not llvm-mc %s -triple=mips64el-unknown-linux -mcpu=r5900 \
# RUN:   --defsym=INVALID=1 2>&1 | FileCheck %s --check-prefix=INVALID
# RUN: not llvm-mc %s -triple=mips64el-unknown-linux -mcpu=mips3 2>&1 \
# RUN:   | FileCheck %s --check-prefix=MIPS3

.ifndef INVALID
# CHECK: mfpc $2, 0     # encoding: [0x01,0xc8,0x02,0x40]
# CHECK: mfpc $3, 1     # encoding: [0x03,0xc8,0x03,0x40]
# CHECK: mtpc $4, 0     # encoding: [0x01,0xc8,0x84,0x40]
# CHECK: mtpc $ra, 1    # encoding: [0x03,0xc8,0x9f,0x40]
# CHECK: mfps $5, 0     # encoding: [0x00,0xc8,0x05,0x40]
# CHECK: mtps $6, 0     # encoding: [0x00,0xc8,0x86,0x40]
# MIPS3: :[[@LINE+1]]:{{[0-9]+}}: error: instruction requires a CPU feature not currently enabled
        mfpc $2, 0
        mfpc $3, 1
        mtpc $4, 0
        mtpc $31, 1
        mfps $5, 0
        mtps $6, 0
.else
# INVALID: :[[@LINE+1]]:{{[0-9]+}}: error: expected 1-bit unsigned immediate
        mfpc $2, 2
# INVALID: :[[@LINE+1]]:{{[0-9]+}}: error: expected 1-bit unsigned immediate
        mtpc $2, 2
# INVALID: :[[@LINE+1]]:{{[0-9]+}}: error: expected '0'
        mfps $2, 1
# INVALID: :[[@LINE+1]]:{{[0-9]+}}: error: expected '0'
        mtps $2, 1
.endif
