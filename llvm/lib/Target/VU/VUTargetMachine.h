//===-- VUTargetMachine.h - Define TargetMachine for VU ---------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_VU_VUTARGETMACHINE_H
#define LLVM_LIB_TARGET_VU_VUTARGETMACHINE_H

#include "VUScheduleChoice.h"
#include "VUSubtarget.h"
#include "llvm/CodeGen/CodeGenTargetMachineImpl.h"
#include <optional>

namespace llvm {

class VUTargetMachine : public CodeGenTargetMachineImpl {
  std::unique_ptr<TargetLoweringObjectFile> TLOF;
  mutable StringMap<std::unique_ptr<VUSubtarget>> SubtargetMap;
  /// The settings of the pipeliner for each function (VUChooseSchedule).
  StringMap<unsigned> Settings;
  /// Those of every function, when they are tried, and where the costs go.
  unsigned TrialSettings = 0;
  VUScheduleCosts *TrialCosts = nullptr;

public:
  VUTargetMachine(const Target &T, const Triple &TT, StringRef CPU,
                  StringRef FS, const TargetOptions &Options,
                  std::optional<Reloc::Model> RM,
                  std::optional<CodeModel::Model> CM, CodeGenOptLevel OL,
                  bool JIT);
  ~VUTargetMachine() override;

  bool isTrial() const { return TrialCosts; }
  void setTrial(unsigned Settings, VUScheduleCosts &Costs) {
    TrialSettings = Settings;
    TrialCosts = &Costs;
  }
  void chooseSettings(StringRef Function, unsigned I) {
    Settings[Function] = I;
  }
  VUScheduleCosts *getTrialCosts() const { return TrialCosts; }
  MachineFunctionInfo *
  createMachineFunctionInfo(BumpPtrAllocator &Allocator, const Function &F,
                            const TargetSubtargetInfo *STI) const override {
    return VUMachineFunctionInfo::create<VUMachineFunctionInfo>(Allocator, F,
                                                                STI);
  }

  const VUSubtarget *getSubtargetImpl(const Function &F) const override;
  /// A function is compiled before its callers, which keep their values in the
  /// registers that it does not use.
  bool useIPRA() const override { return true; }
  TargetPassConfig *createPassConfig(PassManagerBase &PM) override;
  void registerPassBuilderCallbacks(PassBuilder &PB) override;
  TargetTransformInfo getTargetTransformInfo(const Function &F) const override;
  ScheduleDAGInstrs *
  createMachineScheduler(MachineSchedContext *C) const override;
  ScheduleDAGInstrs *
  createPostMachineScheduler(MachineSchedContext *C) const override;
  TargetLoweringObjectFile *getObjFileLowering() const override {
    return TLOF.get();
  }
};

} // namespace llvm

#endif // LLVM_LIB_TARGET_VU_VUTARGETMACHINE_H
