//===-- VUChooseSchedule.cpp - Keep the shortest loops -----------------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// How long a pipelined loop is in the end depends on more than its initiation
// interval: the copies that register allocation leaves, and the order that
// its registers force on the last scheduler. Neither is known to the
// pipeliner, and a schedule that looks better can give a longer loop.
//
// So the module is compiled with several settings of the pipeliner, without
// output, and the loops at the end are measured. Each function is then
// compiled with the settings that gave it the shortest ones. Settings that
// lead to an error, such as a kernel without enough registers, drop out. After
// the first two, no more settings are tried once every loop takes no more
// cycles than its instructions need.
//
//===----------------------------------------------------------------------===//

#include "VU.h"
#include "VUInstrInfo.h"
#include "VUScheduleChoice.h"
#include "VUTargetMachine.h"
#include "VUWords.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/CodeGen/TargetPassConfig.h"
#include "llvm/IR/DiagnosticHandler.h"
#include "llvm/IR/DiagnosticInfo.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Module.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Transforms/Utils/Cloning.h"

using namespace llvm;

#define DEBUG_TYPE "vu-choose-schedule"

static cl::opt<unsigned>
    NumTried("vu-schedules", cl::Hidden, cl::init(~0u),
             cl::desc("The most pipeliner settings to compare for the "
                      "shortest loops; 0 or 1: none"));
static cl::opt<int>
    ForcedSettings("vu-schedule", cl::Hidden, cl::init(-1),
                   cl::desc("Use these pipeliner settings, by number"));

ArrayRef<VUScheduleSettings> llvm::getVUScheduleSettings() {
  static constexpr VUScheduleSettings Settings[] = {
      {1000000, 16, 0, 0}, {0, 2, 0, 0},        {1000000, 16, 1, 0},
      {1000000, 16, 0, 1}, {1000000, 16, 2, 0},
  };
  if (ForcedSettings >= 0 && ForcedSettings < (int)std::size(Settings))
    return ArrayRef(Settings).slice(ForcedSettings, 1);
  return Settings;
}

namespace {
class VUChooseSchedule : public ModulePass {
public:
  static char ID;
  VUChooseSchedule() : ModulePass(ID) {}

  StringRef getPassName() const override { return "VU Choose Schedule"; }
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.addRequired<TargetPassConfig>();
    AU.setPreservesAll();
  }
  bool runOnModule(Module &M) override;
};

/// The cost of each function: the cycles of about 32 iterations of its loops,
/// and half the words outside of them, which the prolog and epilog of a
/// pipelined loop take from those iterations or add to them.
class VUMeasure : public MachineFunctionPass {
  VUScheduleCosts &Costs;

public:
  static char ID;
  VUMeasure(VUScheduleCosts &Costs) : MachineFunctionPass(ID), Costs(Costs) {}

  StringRef getPassName() const override { return "VU Measure"; }
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.setPreservesAll();
    MachineFunctionPass::getAnalysisUsage(AU);
  }
  bool runOnMachineFunction(MachineFunction &MF) override;
};

/// Keeps the diagnostics of a trial to itself.
struct TrialDiagnostics : public DiagnosticHandler {
  bool &Failed;
  TrialDiagnostics(bool &Failed) : Failed(Failed) {}
  bool handleDiagnostics(const DiagnosticInfo &DI) override {
    Failed |= DI.getSeverity() == DS_Error;
    return true;
  }
};
} // namespace

char VUChooseSchedule::ID = 0;
char VUMeasure::ID = 0;

INITIALIZE_PASS(VUChooseSchedule, DEBUG_TYPE, "VU Choose Schedule", false,
                false)

ModulePass *llvm::createVUChooseSchedulePass() {
  return new VUChooseSchedule();
}

FunctionPass *llvm::createVUMeasurePass(VUScheduleCosts &Costs) {
  return new VUMeasure(Costs);
}

bool VUMeasure::runOnMachineFunction(MachineFunction &MF) {
  const TargetSubtargetInfo &STI = MF.getSubtarget();
  const auto &Info = *MF.getInfo<VUMachineFunctionInfo>();
  constexpr unsigned Iterations = 32;
  uint64_t Cycles = 0, Words = 0;
  bool Least = true;
  for (MachineBasicBlock &MBB : MF) {
    SmallVector<VU::Word, 32> W = VU::getWords(MBB);
    if (!MBB.isSuccessor(&MBB) || Info.Rest.contains(&MBB)) {
      Words += W.size();
      continue;
    }
    unsigned C =
        VU::getLoopCycles(W, *STI.getInstrInfo(), STI.getInstrItineraryData(),
                          *STI.getRegisterInfo());
    auto K = Info.Kernels.find(&MBB);
    VUMachineFunctionInfo::Kernel Kernel = {1, Info.MinCycles};
    if (K != Info.Kernels.end())
      Kernel = K->second;
    Cycles += uint64_t(C) * Iterations / Kernel.Unroll;
    Least &= C <= Kernel.MinCycles * Kernel.Unroll;
  }
  Costs.Functions[MF.getName()] = {Cycles + Words / 2, Least,
                                   Info.MinCycles != 0};
  return false;
}

bool VUChooseSchedule::runOnModule(Module &M) {
  auto &PC = getAnalysis<TargetPassConfig>();
  auto &TM = PC.getTM<VUTargetMachine>();
  ArrayRef<VUScheduleSettings> Settings = getVUScheduleSettings();
  if (NumTried <= 1 || Settings.size() == 1 || TM.isTrial() ||
      PC.hasLimitedCodeGenPipeline() || M.empty())
    return false;

  LLVMContext &Ctx = M.getContext();
  struct Choice {
    uint64_t Cycles;
    unsigned Settings;
    bool Least;
  };
  StringMap<Choice> Best;
  bool Pipelined = false;
  std::unique_ptr<DiagnosticHandler> Handler = Ctx.getDiagnosticHandler();
  for (unsigned I = 0, E = std::min<size_t>(NumTried, Settings.size()); I != E;
       ++I) {
    std::unique_ptr<TargetMachine> Trial(TM.getTarget().createTargetMachine(
        TM.getTargetTriple(), TM.getTargetCPU(), TM.getTargetFeatureString(),
        TM.Options, TM.getRelocationModel(), TM.getCodeModel(),
        TM.getOptLevel()));
    VUScheduleCosts Costs;
    static_cast<VUTargetMachine &>(*Trial).setTrial(I, Costs);
    std::unique_ptr<Module> Copy = CloneModule(M);
    bool Failed = false;
    Ctx.setDiagnosticHandler(std::make_unique<TrialDiagnostics>(Failed));
    {
      legacy::PassManager PM;
      raw_null_ostream Out;
      Failed |= Trial->addPassesToEmitFile(PM, Out, nullptr,
                                           CodeGenFileType::AssemblyFile);
      if (!Failed)
        PM.run(*Copy);
    }
    if (Failed) {
      LLVM_DEBUG(dbgs() << "VU: settings " << I << " lead to an error\n");
      continue;
    }
    bool Least = true;
    for (const auto &F : Costs.Functions) {
      const auto &C = F.second;
      LLVM_DEBUG(dbgs() << "VU: " << F.first() << " with settings " << I
                        << " costs " << C.Cycles << (C.Least ? " (least)" : "")
                        << "\n");
      auto [It, New] =
          Best.try_emplace(F.first(), Choice{C.Cycles, I, C.Least});
      if (!New && C.Cycles < It->second.Cycles)
        It->second = {C.Cycles, I, C.Least};
      Least &= It->second.Least;
      Pipelined |= C.Pipelined;
    }
    // The search with random moves and the one without are always compared:
    // of two loops as short as they can be, one can need fewer words around
    // it. If neither finds a schedule, the others do not either.
    if (I >= 1 && (Least || !Pipelined))
      break;
  }
  Ctx.setDiagnosticHandler(std::move(Handler));
  for (const auto &F : Best)
    TM.chooseSettings(F.first(), F.second.Settings);
  return false;
}
