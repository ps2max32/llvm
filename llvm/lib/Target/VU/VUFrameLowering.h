//===-- VUFrameLowering.h - VU frame lowering -------------------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_VU_VUFRAMELOWERING_H
#define LLVM_LIB_TARGET_VU_VUFRAMELOWERING_H

#include "llvm/CodeGen/TargetFrameLowering.h"

namespace llvm {

/// Micro programs have no stack: VU data memory is laid out by the program.
/// Functions do not call themselves, so the spill slots of each have a fixed
/// place, under those of the functions that it calls.
class VUFrameLowering : public TargetFrameLowering {
public:
  VUFrameLowering()
      : TargetFrameLowering(StackGrowsDown, Align(16), 0, Align(16)) {}

  void emitPrologue(MachineFunction &MF, MachineBasicBlock &MBB) const override;
  void emitEpilogue(MachineFunction &MF, MachineBasicBlock &MBB) const override;

  /// The quadwords of spill slots that the calls in \p MF need: the most that
  /// one of the functions, compiled before it, takes with its own calls.
  static unsigned getCalleeFrameQW(const MachineFunction &MF);

protected:
  bool hasFPImpl(const MachineFunction &MF) const override { return false; }
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_VU_VUFRAMELOWERING_H
