//===-- VUFlagTests.cpp - Expand tests of the status flags ----------------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// Every FMAC operation sets the MAC and status flags, and a test (FSAND) sees
// those of the last one that was issued 4 or more cycles before it. The
// instructions do not have the flags among their results, which would only
// hold up the passes before register allocation: a comparison and its test are
// one instruction there (FLAG_SUB).
//
// This pass, the last one before the instructions are scheduled, expands
// FLAG_SUB and gives every FMAC operation of the function the flags (SF) as a
// result, dead but for the tested ones. The scheduler and the packetizer then
// keep the others out from between an operation and its test;
// VULoopScheduler, which has the cycles, puts them in the 3 words before the
// test, and VUHazards keeps the 4 cycles. A function without tests is not
// changed.
//
//===----------------------------------------------------------------------===//

#include "MCTargetDesc/VUMCTargetDesc.h"
#include "VU.h"
#include "VUInstrInfo.h"
#include "VUSubtarget.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/CodeGen/MachineInstrBuilder.h"

using namespace llvm;

#define DEBUG_TYPE "vu-flag-tests"

namespace {
class VUFlagTests : public MachineFunctionPass {
public:
  static char ID;
  VUFlagTests() : MachineFunctionPass(ID) {}

  StringRef getPassName() const override { return "VU Flag Tests"; }
  bool runOnMachineFunction(MachineFunction &MF) override;
};
} // namespace

char VUFlagTests::ID = 0;

INITIALIZE_PASS(VUFlagTests, DEBUG_TYPE, "VU Flag Tests", false, false)

FunctionPass *llvm::createVUFlagTestsPass() { return new VUFlagTests(); }

/// FLAG_SUB d, t, a, fa, b, fb, m -> SUB<fb>.<fa> t, a, b; FSAND d, m
static void expandFlagSub(MachineInstr &MI, const TargetInstrInfo &TII) {
  static constexpr unsigned Sub[] = {VU::SUBx, VU::SUBy, VU::SUBz, VU::SUBw};
  MachineBasicBlock &MBB = *MI.getParent();
  const DebugLoc &DL = MI.getDebugLoc();
  BuildMI(MBB, MI, DL, TII.get(Sub[MI.getOperand(5).getImm()]))
      .add(MI.getOperand(1))
      .addImm(8 >> MI.getOperand(3).getImm())
      .add(MI.getOperand(2))
      .add(MI.getOperand(4))
      .addReg(VU::SF, RegState::ImplicitDefine);
  BuildMI(MBB, MI, DL, TII.get(VU::FSAND))
      .add(MI.getOperand(0))
      .add(MI.getOperand(6));
  MI.eraseFromParent();
}

bool VUFlagTests::runOnMachineFunction(MachineFunction &MF) {
  const TargetInstrInfo &TII = *MF.getSubtarget().getInstrInfo();
  bool Changed = false;
  for (MachineBasicBlock &MBB : MF)
    for (MachineInstr &MI : make_early_inc_range(MBB))
      if (MI.getOpcode() == VU::FLAG_SUB) {
        expandFlagSub(MI, TII);
        Changed = true;
      }
  if (!Changed)
    return false;
  for (MachineBasicBlock &MBB : MF)
    for (MachineInstr &MI : MBB)
      if (VU::setsFlags(MI.getDesc()) &&
          !MI.modifiesRegister(VU::SF, /*TRI=*/nullptr))
        MI.addOperand(MF, MachineOperand::CreateReg(
                              VU::SF, /*isDef=*/true, /*isImp=*/true,
                              /*isKill=*/false, /*isDead=*/true));
  return true;
}
