//===-- VUScheduleChoice.h - Schedules to compare --------------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// The settings of the pipeliner that VUChooseSchedule compares, and what a
// compilation with one of them gave.
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_VU_VUSCHEDULECHOICE_H
#define LLVM_LIB_TARGET_VU_VUSCHEDULECHOICE_H

#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/StringMap.h"
#include "llvm/CodeGen/MachineFunction.h"

namespace llvm {
/// How the pipeliner searches (MachinePipelinerPolicy).
struct VUScheduleSettings {
  uint64_t AnnealMoves;
  unsigned Attempts;
  /// Added to the least initiation interval.
  unsigned ExtraII;
  unsigned Seed;
};

/// The settings, in the order in which they are tried. The first is used where
/// nothing is compared.
ArrayRef<VUScheduleSettings> getVUScheduleSettings();

/// What the functions of a module cost with one of the settings.
struct VUScheduleCosts {
  struct Cost {
    uint64_t Cycles;
    /// The loops can not be shorter: no other setting has to be tried.
    bool Least;
    /// A loop is pipelined.
    bool Pipelined;
  };
  StringMap<Cost> Functions;
};

/// The pipelined loops of a function, for its cost.
struct VUMachineFunctionInfo : public MachineFunctionInfo {
  struct Kernel {
    /// The iterations in one pass, and the fewest cycles that each can take.
    unsigned Unroll, MinCycles;
  };
  /// Those that are unrolled.
  DenseMap<const MachineBasicBlock *, Kernel> Kernels;
  /// The fewest cycles of an iteration of any pipelined loop, or 0.
  unsigned MinCycles = 0;
  /// The loops for the iterations that a kernel leaves.
  DenseMap<const MachineBasicBlock *, bool> Rest;

  VUMachineFunctionInfo(const Function &, const TargetSubtargetInfo *) {}
};
} // namespace llvm

#endif // LLVM_LIB_TARGET_VU_VUSCHEDULECHOICE_H
