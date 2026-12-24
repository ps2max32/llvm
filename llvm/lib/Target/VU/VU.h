//===-- VU.h - Top-level interface for the VU target ------------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_VU_VU_H
#define LLVM_LIB_TARGET_VU_VU_H

#include "llvm/IR/Function.h"
#include "llvm/IR/PassManager.h"
#include "llvm/Support/CodeGen.h"

namespace llvm {
struct VUScheduleCosts;
class FunctionPass;
class ModulePass;
class PassRegistry;
class VUTargetMachine;

FunctionPass *createVUISelDag(VUTargetMachine &TM, CodeGenOptLevel OptLevel);
FunctionPass *createVUDelaySlotFillerPass();
FunctionPass *createVUFlagTestsPass();
FunctionPass *createVUPacketizerPass();
FunctionPass *createVUFoldQPass();
FunctionPass *createVUInvariantFieldsPass();
FunctionPass *createVUBalancePipesPass();
FunctionPass *createVULoopAliasScopesPass();
FunctionPass *createVUPackConstantsPass();
FunctionPass *createVUFoldQCopiesPass();
ModulePass *createVUChooseSchedulePass();
FunctionPass *createVUMeasurePass(VUScheduleCosts &Costs);
FunctionPass *createVUFoldInsertFieldPass();
FunctionPass *createVUHazardsPass();
FunctionPass *createVULoopCopiesPass();
FunctionPass *createVULoopLayoutPass();
FunctionPass *createVULoopSchedulerPass();
FunctionPass *createVULowerMemoryPass();
ModulePass *createVUEntryLoweringPass();
ModulePass *createVUHLSLAdapterPass();
FunctionPass *createVUNarrowIntPass();
FunctionPass *createVUSinkFieldsPass();

void initializeVUAsmPrinterPass(PassRegistry &);
void initializeVUChooseSchedulePass(PassRegistry &);
void initializeVUDAGToDAGISelLegacyPass(PassRegistry &);
void initializeVUDelaySlotFillerPass(PassRegistry &);
void initializeVUFlagTestsPass(PassRegistry &);
void initializeVUPacketizerPass(PassRegistry &);
void initializeVUFoldQPass(PassRegistry &);
void initializeVUInvariantFieldsPass(PassRegistry &);
void initializeVUBalancePipesPass(PassRegistry &);
void initializeVULoopAliasScopesPass(PassRegistry &);
void initializeVUPackConstantsPass(PassRegistry &);
void initializeVUFoldQCopiesPass(PassRegistry &);
void initializeVUFoldInsertFieldPass(PassRegistry &);
void initializeVUHazardsPass(PassRegistry &);
void initializeVULoopCopiesPass(PassRegistry &);
void initializeVULoopLayoutPass(PassRegistry &);
void initializeVULoopSchedulerPass(PassRegistry &);
void initializeVULowerMemoryPass(PassRegistry &);
void initializeVUEntryLoweringLegacyPass(PassRegistry &);
void initializeVUHLSLAdapterLegacyPass(PassRegistry &);
void initializeVUNarrowIntPass(PassRegistry &);
void initializeVUSinkFieldsPass(PassRegistry &);

namespace VU {
/// Set by VUEntryLowering on the functions of a program that stay functions,
/// called with BAL; the others are the programs.
inline constexpr char CalleeAttr[] = "vu-callee";
/// The data layout that the structs behind the pointers of a noinline function
/// have, when it is not the module's.
inline constexpr char StructLayoutAttr[] = "vu-struct-layout";
inline bool isCallee(const Function &F) {
  return F.hasFnAttribute(CalleeAttr);
}
} // namespace VU

/// Address spaces of the globals of an entry function (VUEntryLowering).
/// Pointers of all of them are byte addresses of VU data memory.
namespace VUAS {
enum : unsigned {
  Memory = 0,
  Uniform = 1,
  Items = 4,
  Private = 5,
  Const = 6, // constant tables (VUHLSLAdapter), written by the EE
};
} // namespace VUAS

class VUEntryLoweringPass : public RequiredPassInfoMixin<VUEntryLoweringPass> {
public:
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &AM);
};

/// clang's HLSL output for SPIR-V as VU entry functions (VUHLSLAdapter.cpp).
class VUHLSLAdapterPass : public RequiredPassInfoMixin<VUHLSLAdapterPass> {
public:
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &AM);
};
} // namespace llvm

#endif // LLVM_LIB_TARGET_VU_VU_H
