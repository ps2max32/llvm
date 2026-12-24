//===-- VUHLSLAdapter.cpp - HLSL from clang's SPIR-V output to VU ---------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// HLSL for the VUs is compiled by clang for SPIR-V
// (-triple spirv-unknown-vulkan1.3-library) and then by `opt -mtriple=vu`.
// clang's output has the shape of a VU entry function already; this pass turns
// it into one (VUEntryABI.md) and gives the module the VU data layout:
//
//  * a compute entry ("hlsl.shader") becomes a "vu-entry"; a vertex shader is a
//    function that one of them calls (maxsdk's tools/vushell.py writes the
//    program around it), and its own entry goes away;
//  * cbuffer members (address space 12, !hlsl.cbs) become uniforms at the
//    offsets of clang's cbuffer layout, the cbuffers one after the other;
//  * the one structured buffer of a program becomes its items, GetDimensions
//    the item count and SV_DispatchThreadID the item index; in register space 1
//    (vu.hlsli's VU_MEMORY) it is VU data memory itself, from quadword 0, and
//    the program has no items;
//  * a static that the program writes keeps its value from item to item, and a
//    constant array read at run-time indices becomes a table in data memory;
//  * clang's SPIR-V intrinsics become generic IR, and the convergence tokens
//    go away;
//  * calls to the functions that vu.hlsli declares without a body,
//    vu::__<name>, become the VU intrinsics llvm.vu.<name> (clip, fcand,
//    fcor, fcget, xtop, xitop, xgkick and yield).
//
//===----------------------------------------------------------------------===//

#include "VU.h"
#include "llvm/ADT/StringExtras.h"
#include "llvm/ADT/StringSwitch.h"
#include "llvm/Analysis/ConstantFolding.h"
#include "llvm/Analysis/ValueTracking.h"
#include "llvm/Analysis/VectorUtils.h"
#include "llvm/IR/DiagnosticInfo.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/IntrinsicsSPIRV.h"
#include "llvm/IR/IntrinsicsVU.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Operator.h"
#include "llvm/IR/PassManager.h"
#include "llvm/IR/ReplaceConstant.h"
#include "llvm/Pass.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/MathExtras.h"
#include "llvm/TargetParser/Triple.h"
#include "llvm/Transforms/Utils/Cloning.h"
#include "llvm/Transforms/Utils/Local.h"
#include <map>

using namespace llvm;

#define DEBUG_TYPE "vu-hlsl-adapter"

static cl::opt<unsigned>
    SpillQW("vu-spill-qw",
            cl::desc("quadwords at the top of VU data memory for spills"),
            cl::init(0));
static cl::opt<std::string>
    HeaderPrefix("vu-header-prefix",
                 cl::desc("prefix of the layout header's macros"),
                 cl::init("VU_"));
static cl::opt<std::string>
    CPU("vu-cpu", cl::desc("the unit that runs the program: vu0 or vu1"), cl::init(""));

namespace {
/// SPIR-V address spaces of clang's HLSL output.
enum : unsigned {
  SPVInput = 7,
  SPVOutput = 8,
  SPVPrivate = 10,
  SPVDevice = 11,
  SPVConstant = 12,
};

class Adapter {
  Module &M;
  LLVMContext &Ctx;
  Function *Entry = nullptr; // the first of Entries
  /// The programs of the module: one, or several compute programs over VU
  /// data memory (VU_MEMORY).
  SmallVector<Function *, 2> Entries;
  bool Failed = false;

  void error(const Twine &Msg) {
    if (Entry)
      Ctx.diagnose(DiagnosticInfoUnsupported(*Entry, "VU: " + Msg));
    else
      Ctx.emitError("VU: " + Msg);
    Failed = true;
  }

  void replaceGlobalBy(GlobalVariable *Old, GlobalVariable *New);
  void dropConvergence();
  void lowerCBuffers(const DataLayout &SrcDL);
  GlobalVariable *addUniform(StringRef Name, Type *T, uint64_t Offset);
  void lowerStatics(const DataLayout &SrcDL);
  void lowerConstTable(GlobalVariable &GV, const DataLayout &SrcDL);
  void lowerResources();
  void lowerIntrinsics();
  void lowerVUFunctions();
  void collectEntries();

public:
  Adapter(Module &M) : M(M), Ctx(M.getContext()) {}
  bool run();
};
} // namespace

/// Uses of \p Old go to \p New, through an address space cast.
void Adapter::replaceGlobalBy(GlobalVariable *Old, GlobalVariable *New) {
  New->takeName(Old);
  Old->replaceAllUsesWith(ConstantExpr::getAddrSpaceCast(New, Old->getType()));
  Old->eraseFromParent();
}

void Adapter::dropConvergence() {
  // The VU has one thread: the convergence tokens mean nothing.
  for (Function &F : M)
    for (Instruction &I : make_early_inc_range(instructions(F))) {
      auto *CB = dyn_cast<CallBase>(&I);
      if (!CB)
        continue;
      if (CB->getOperandBundle(LLVMContext::OB_convergencectrl)) {
        CallBase *New = CallBase::removeOperandBundle(
            CB, LLVMContext::OB_convergencectrl, CB->getIterator());
        CB->replaceAllUsesWith(New);
        CB->eraseFromParent();
      }
    }
  for (Function &F : M)
    for (Instruction &I : make_early_inc_range(instructions(F)))
      if (auto *II = dyn_cast<IntrinsicInst>(&I))
        switch (II->getIntrinsicID()) {
        case Intrinsic::experimental_convergence_entry:
        case Intrinsic::experimental_convergence_anchor:
        case Intrinsic::experimental_convergence_loop:
          II->replaceAllUsesWith(PoisonValue::get(II->getType()));
          II->eraseFromParent();
          break;
        default:
          break;
        }
  for (Function &F : M)
    F.removeFnAttr(Attribute::Convergent);
}

/// The layout struct of a cbuffer handle type
/// target("spirv.VulkanBuffer", %__cblayout_X, ...).
static StructType *getCBufferLayout(Type *T) {
  auto *TT = dyn_cast<TargetExtType>(T);
  if (!TT || TT->getNumTypeParameters() < 1)
    return nullptr;
  return dyn_cast<StructType>(TT->getTypeParameter(0));
}

/// A uniform at byte \p Offset.
GlobalVariable *Adapter::addUniform(StringRef Name, Type *T, uint64_t Offset) {
  auto *New = new GlobalVariable(
      M, T, /*isConstant=*/false, GlobalValue::ExternalLinkage, nullptr, Name,
      nullptr, GlobalValue::NotThreadLocal, VUAS::Uniform);
  New->setMetadata("vu.uniform",
                   MDNode::get(Ctx, ConstantAsMetadata::get(ConstantInt::get(
                                        Type::getInt32Ty(Ctx), Offset))));
  return New;
}

void Adapter::lowerCBuffers(const DataLayout &SrcDL) {
  NamedMDNode *CBs = M.getNamedMetadata("hlsl.cbs");
  if (!CBs)
    return;
  uint64_t Base = 0;
  for (MDNode *CB : CBs->operands()) {
    if (!CB->getNumOperands())
      continue;
    auto *VM = dyn_cast_or_null<ValueAsMetadata>(CB->getOperand(0).get());
    auto *Handle = VM ? dyn_cast<GlobalVariable>(VM->getValue()) : nullptr;
    StructType *Layout =
        Handle ? getCBufferLayout(Handle->getValueType()) : nullptr;
    if (!Layout) {
      error("cbuffer without a layout");
      continue;
    }
    // The members are the elements of the layout that are not padding.
    uint64_t Offset = 0;
    unsigned Member = 1;
    for (Type *ET : Layout->elements()) {
      uint64_t Size;
      auto *TT = dyn_cast<TargetExtType>(ET);
      if (TT && TT->getName() == "spirv.Padding") {
        Offset += TT->getIntParameter(0);
        continue;
      }
      Size = SrcDL.getTypeAllocSize(ET);
      if (Member < CB->getNumOperands())
        if (auto *VM =
                dyn_cast_or_null<ValueAsMetadata>(CB->getOperand(Member).get()))
          if (auto *GV = dyn_cast<GlobalVariable>(VM->getValue())) {
            GlobalVariable *New =
                addUniform("", GV->getValueType(), Base + Offset);
            replaceGlobalBy(GV, New);
          }
      ++Member;
      Offset += Size;
    }
    // The next cbuffer starts on a quadword.
    Base += alignTo(Offset, 16);
    // The handle and its creation are not needed.
    for (User *U : make_early_inc_range(Handle->users()))
      if (auto *SI = dyn_cast<StoreInst>(U)) {
        Value *V = SI->getValueOperand();
        SI->eraseFromParent();
        RecursivelyDeleteTriviallyDeadInstructions(V);
      }
  }
  CBs->eraseFromParent();
}

/// uitofp of \p Src or values loaded from it, also of their fields, is sitofp.
static void makeSignedConversions(Value *Src) {
  SmallVector<Value *, 8> Work;
  for (User *U : Src->users())
    Work.push_back(U);
  while (!Work.empty()) {
    Value *V = Work.pop_back_val();
    if (isa<ConstantExpr, AddrSpaceCastInst, LoadInst, ShuffleVectorInst,
            ExtractElementInst>(V)) {
      for (User *U : V->users())
        Work.push_back(U);
      continue;
    }
    if (auto *UI = dyn_cast<UIToFPInst>(V)) {
      auto *SI = new SIToFPInst(UI->getOperand(0), UI->getType(), "",
                                UI->getIterator());
      SI->takeName(UI);
      SI->copyIRFlags(UI);
      UI->replaceAllUsesWith(SI);
      UI->eraseFromParent();
    }
  }
}

/// \p V is the same for every vertex: made of uniforms and constants only.
static bool isUniformValue(Value *V, unsigned Depth = 0) {
  if (isa<Constant>(V))
    return true;
  auto *I = dyn_cast<Instruction>(V);
  if (!I || Depth > 8)
    return false;
  if (auto *LI = dyn_cast<LoadInst>(I)) {
    auto *GV = dyn_cast<GlobalVariable>(
        getUnderlyingObject(LI->getPointerOperand()));
    return LI->isSimple() && GV && GV->getAddressSpace() == VUAS::Uniform &&
           LI->getPointerOperand()->stripInBoundsConstantOffsets() == GV;
  }
  if (!isa<ShuffleVectorInst, ExtractElementInst, InsertElementInst,
           BinaryOperator, UnaryOperator>(I))
    return false;
  return all_of(I->operands(),
                [&](Value *Op) { return isUniformValue(Op, Depth + 1); });
}

/// The vector that \p V only takes apart and puts together again, field by
/// field, as llvm.matrix.multiply's expansion does; otherwise \p V.
static Value *skipRebuild(Value *V) {
  auto *VT = dyn_cast<FixedVectorType>(V->getType());
  if (!VT)
    return V;
  Value *Src = nullptr;
  unsigned N = VT->getNumElements(), Seen = 0;
  for (Value *I = V; Seen != (1u << N) - 1;) {
    auto *Ins = dyn_cast<InsertElementInst>(I);
    auto *Ext = Ins ? dyn_cast<ExtractElementInst>(Ins->getOperand(1)) : nullptr;
    auto *To = Ins ? dyn_cast<ConstantInt>(Ins->getOperand(2)) : nullptr;
    auto *From = Ext ? dyn_cast<ConstantInt>(Ext->getIndexOperand()) : nullptr;
    if (!To || !From || To->getZExtValue() != From->getZExtValue() ||
        To->getZExtValue() >= N || (Seen & (1u << To->getZExtValue())) ||
        Ext->getVectorOperandType() != VT ||
        (Src && Src != Ext->getVectorOperand()))
      return V;
    Src = Ext->getVectorOperand();
    Seen |= 1u << To->getZExtValue();
    I = Ins->getOperand(0);
  }
  return Src;
}

namespace {
/// The viewport on a position in clip space, before the division by w:
/// v -> v * scale + v.wwww * move (scale.w 1, move.w 0). It is linear, so for
/// a position that is a sum of uniform vectors times scalars, as mul(mvp, v)
/// makes it, it goes to the uniform vectors: once per draw, not per vertex.
struct Viewport {
  IRBuilder<> &B;
  Value *Scale, *Move;

  Value *direct(Value *V) {
    Value *W = B.CreateShuffleVector(V, {3, 3, 3, 3});
    return B.CreateFAdd(B.CreateFMul(V, Scale), B.CreateFMul(W, Move));
  }

  static bool isLinear(Value *V, bool &AnyVertex, unsigned Depth = 0) {
    V = skipRebuild(V);
    if (isUniformValue(V))
      return true;
    AnyVertex = true;
    auto *BO = dyn_cast<BinaryOperator>(V);
    if (!BO || Depth > 16)
      return false;
    Value *L = BO->getOperand(0), *R = BO->getOperand(1);
    switch (BO->getOpcode()) {
    case Instruction::FAdd:
    case Instruction::FSub:
      return isLinear(L, AnyVertex, Depth + 1) &&
             isLinear(R, AnyVertex, Depth + 1);
    case Instruction::FMul:
      return (isUniformValue(L) && isSplatValue(R)) ||
             (isUniformValue(R) && isSplatValue(L));
    default:
      return false;
    }
  }

  Value *linear(Value *V) {
    V = skipRebuild(V);
    if (isUniformValue(V))
      return direct(V);
    auto *BO = cast<BinaryOperator>(V);
    Value *L = BO->getOperand(0), *R = BO->getOperand(1);
    if (BO->getOpcode() != Instruction::FMul)
      L = linear(L), R = linear(R);
    else if (isUniformValue(L))
      L = direct(L);
    else
      R = direct(R);
    Value *New = B.CreateBinOp(BO->getOpcode(), L, R);
    if (auto *I = dyn_cast<Instruction>(New))
      I->copyIRFlags(BO);
    return New;
  }

  Value *apply(Value *V) {
    bool AnyVertex = false;
    return isLinear(V, AnyVertex) && AnyVertex ? linear(V) : direct(V);
  }
};
} // namespace

/// The elements of the constant \p C, an array of arrays ... of \p E.
static bool flattenTable(Constant *C, Type *E, SmallVectorImpl<Constant *> &Out) {
  if (C->getType() == E) {
    Out.push_back(C);
    return true;
  }
  auto *AT = dyn_cast<ArrayType>(C->getType());
  if (!AT)
    return false;
  for (uint64_t I = 0; I != AT->getNumElements(); ++I)
    if (!flattenTable(C->getAggregateElement(I), E, Out))
      return false;
  return true;
}

/// The 32 bits of field \p L of the table element \p C.
static uint32_t tableBits(Constant *C, unsigned L) {
  Constant *F = C->getType()->isVectorTy() ? C->getAggregateElement(L) : C;
  if (!F || isa<UndefValue>(F))
    return 0;
  if (auto *CF = dyn_cast<ConstantFP>(F))
    return uint32_t(CF->getValueAPF().bitcastToAPInt().getZExtValue());
  if (auto *CI = dyn_cast<ConstantInt>(F))
    return uint32_t(CI->getSExtValue());
  return 0;
}

/// A constant array that the program reads at run-time indices: the VU
/// loads quadwords only, so each element (a 32-bit scalar or a vector of up
/// to four) gets a quadword of its own, in a new global in VUAS::Const that
/// VUEntryLowering places in data memory. Byte offset e * size + f of the
/// array becomes e * 16 + f; loads at constant offsets are folded.
void Adapter::lowerConstTable(GlobalVariable &GV, const DataLayout &SrcDL) {
  StringRef Name = GV.getName();
  Type *E = GV.getValueType();
  while (auto *AT = dyn_cast<ArrayType>(E))
    E = AT->getElementType();
  Type *S = E->getScalarType();
  auto *VT = dyn_cast<FixedVectorType>(E);
  if (!(S->isFloatTy() || S->isIntegerTy(32)) ||
      (VT && VT->getNumElements() > 4) || !(VT || E == S)) {
    error("static const " + Name +
          ": a table read at run-time indices has elements of float or int, "
          "or vectors of up to four");
    return;
  }
  uint64_t ES = SrcDL.getTypeAllocSize(E);
  unsigned BW = SrcDL.getIndexTypeSizeInBits(GV.getType());

  convertUsersOfConstantsToInstructions({&GV});
  SmallVector<LoadInst *, 8> Loads;
  SmallVector<Value *, 8> Work{&GV};
  while (!Work.empty()) {
    Value *V = Work.pop_back_val();
    for (User *U : V->users()) {
      if (auto *LI = dyn_cast<LoadInst>(U)) {
        Loads.push_back(LI);
      } else if (isa<GetElementPtrInst>(U)) {
        Work.push_back(U);
      } else {
        error("static const " + Name +
              ": a table read at run-time indices is only read, through "
              "array indices");
        return;
      }
    }
  }

  SmallVector<Constant *, 64> Elems;
  if (!flattenTable(GV.getInitializer(), E, Elems)) {
    error("static const " + Name + ": an array of arrays of its elements");
    return;
  }
  Type *I32 = Type::getInt32Ty(Ctx);
  auto *QT = FixedVectorType::get(I32, 4);
  SmallVector<Constant *, 64> QWs;
  for (Constant *C : Elems) {
    Constant *F[4];
    for (unsigned L = 0; L != 4; ++L)
      F[L] = ConstantInt::get(I32, L < (VT ? VT->getNumElements() : 1)
                                       ? tableBits(C, L)
                                       : 0);
    QWs.push_back(ConstantVector::get(F));
  }
  auto *TT = ArrayType::get(QT, QWs.size());
  auto *New = new GlobalVariable(
      M, TT, /*isConstant=*/true, GlobalValue::InternalLinkage,
      ConstantArray::get(TT, QWs), "", nullptr, GlobalValue::NotThreadLocal,
      VUAS::Const);
  New->setAlignment(Align(16));

  const DataLayout &DL = M.getDataLayout();
  Type *IdxTy = DL.getIndexType(New->getType());
  for (LoadInst *LI : Loads) {
    // The offset of the load: the sum of the GEPs to it.
    SmallMapVector<Value *, APInt, 4> Vars;
    APInt Off(BW, 0);
    Value *P = LI->getPointerOperand();
    bool OK = true;
    while (P != &GV && OK) {
      auto *GEP = cast<GEPOperator>(P);
      OK = GEP->collectOffset(SrcDL, BW, Vars, Off);
      P = GEP->getPointerOperand();
    }
    uint64_t Bytes = SrcDL.getTypeStoreSize(LI->getType());
    int64_t C = Off.getSExtValue();
    int64_t Elem = C >= 0 ? C / int64_t(ES) : -((-C + ES - 1) / ES);
    int64_t Field = C - Elem * int64_t(ES);
    for (auto &[V, Scale] : Vars)
      OK &= Scale.srem(ES) == 0;
    if (!OK || Field + Bytes > ES) {
      error("static const " + Name +
            ": a load that is not of one element of the table");
      continue;
    }
    if (Vars.empty()) {
      if (Constant *K = ConstantFoldLoadFromConst(GV.getInitializer(),
                                                  LI->getType(), Off, SrcDL)) {
        LI->replaceAllUsesWith(K);
        continue;
      }
    }
    IRBuilder<> B(LI);
    Value *NewOff = ConstantInt::get(IdxTy, Elem * 16 + Field);
    for (auto &[V, Scale] : Vars) {
      int64_t K = Scale.sdiv(ES).getSExtValue() * 16;
      NewOff = B.CreateAdd(
          NewOff, B.CreateMul(B.CreateSExtOrTrunc(V, IdxTy),
                              ConstantInt::get(IdxTy, K)));
    }
    LI->setOperand(0, B.CreatePtrAdd(New, NewOff));
  }
  if (Failed)
    return;
  for (LoadInst *LI : Loads)
    if (LI->use_empty())
      LI->eraseFromParent();
  // The GEPs to the old global, now unused.
  for (bool Changed = true; Changed;) {
    Changed = false;
    for (User *U : make_early_inc_range(GV.users()))
      if (auto *I = dyn_cast<Instruction>(U)) {
        Changed |= RecursivelyDeleteTriviallyDeadInstructions(I);
      }
  }
  // Dead GEP chains below the first level.
  for (Function &F : M)
    for (Instruction &I : make_early_inc_range(instructions(F)))
      if (isa<GetElementPtrInst>(&I) && I.use_empty())
        I.eraseFromParent();
  New->takeName(&GV);
  if (GV.use_empty())
    GV.eraseFromParent();
  if (New->use_empty())
    New->eraseFromParent();
}

void Adapter::lowerStatics(const DataLayout &SrcDL) {
  for (GlobalVariable &GV : make_early_inc_range(M.globals())) {
    if (GV.getAddressSpace() != SPVPrivate || GV.getName().starts_with("llvm."))
      continue;
    bool Written = any_of(GV.users(), [&](User *U) {
      auto *SI = dyn_cast<StoreInst>(U);
      return SI && SI->getPointerOperand() == &GV;
    });
    if (!Written) {
      // A constant array that is still read after clang's folding.
      if (GV.hasInitializer() && isa<ArrayType>(GV.getValueType()) &&
          !GV.use_empty())
        lowerConstTable(GV, SrcDL);
      continue;
    }
    // A static that the program writes keeps its value from item to item.
    auto *New = new GlobalVariable(
        M, GV.getValueType(), /*isConstant=*/false,
        GlobalValue::InternalLinkage,
        GV.hasInitializer() ? GV.getInitializer() : nullptr, "", nullptr,
        GlobalValue::NotThreadLocal, VUAS::Private);
    New->setMetadata("vu.carry", MDNode::get(Ctx, {}));
    replaceGlobalBy(&GV, New);
  }
}

/// The spv.resource.handlefrombinding (or -implicitbinding) call that makes
/// the resource handle \p V: itself, or what is stored in the global that a
/// function reads it from, also through the PHIs of a loop.
static IntrinsicInst *getHandle(Value *V) {
  SmallVector<Value *, 4> Work{V};
  SmallPtrSet<Value *, 8> Seen;
  IntrinsicInst *Handle = nullptr;
  GlobalVariable *From = nullptr;
  while (!Work.empty()) {
    V = Work.pop_back_val();
    if (!Seen.insert(V).second)
      continue;
    if (auto *PN = dyn_cast<PHINode>(V)) {
      append_range(Work, PN->incoming_values());
      continue;
    }
    if (auto *II = dyn_cast<IntrinsicInst>(V)) {
      if (Handle && Handle != II)
        return nullptr;
      Handle = II;
      continue;
    }
    auto *LI = dyn_cast<LoadInst>(V);
    auto *GV = LI ? dyn_cast<GlobalVariable>(LI->getPointerOperand()) : nullptr;
    if (!GV || (From && From != GV))
      return nullptr;
    From = GV;
  }
  if (From && !Handle)
    for (User *U : From->users())
      if (auto *SI = dyn_cast<StoreInst>(U);
          SI && SI->getPointerOperand() == From)
        if (auto *II = dyn_cast<IntrinsicInst>(SI->getValueOperand()))
          return II;
  return From ? nullptr : Handle;
}

void Adapter::lowerResources() {
  // The items; or VU data memory itself (vu.hlsli's VU_MEMORY, register space
  // 1), by its register: 0, and the views of it.
  std::map<unsigned, GlobalVariable *> Buffers;
  bool Memory = false;
  DenseMap<IntrinsicInst *, GlobalVariable *> Handles;
  SmallVector<IntrinsicInst *, 8> Dead;
  for (Function &F : M)
    for (Instruction &I : instructions(F)) {
      auto *II = dyn_cast<IntrinsicInst>(&I);
      if (!II ||
          (II->getIntrinsicID() != Intrinsic::spv_resource_handlefrombinding &&
           II->getIntrinsicID() !=
               Intrinsic::spv_resource_handlefromimplicitbinding))
        continue;
      Dead.push_back(II);
      auto *TT = dyn_cast<TargetExtType>(II->getType());
      if (!TT || TT->getNumTypeParameters() < 1) {
        error("unsupported resource");
        continue;
      }
      Type *T = TT->getTypeParameter(0);
      // A cbuffer's handle (see lowerCBuffers).
      auto *ST = dyn_cast<StructType>(T);
      if (II->use_empty() ||
          (ST && ST->hasName() && ST->getName().starts_with("__cblayout")))
        continue;
      auto Arg = [&](unsigned N) -> uint64_t {
        auto *CI = dyn_cast<ConstantInt>(II->getArgOperand(N));
        return CI ? CI->getZExtValue() : 0;
      };
      bool IsMemory =
          II->getIntrinsicID() == Intrinsic::spv_resource_handlefrombinding &&
          Arg(0) == 1;
      if (!Buffers.empty() && IsMemory != Memory) {
        error("a compute program has items or VU_MEMORY, not both");
        continue;
      }
      Memory = IsMemory;
      GlobalVariable *&Buf = Buffers[Memory ? Arg(1) : 0];
      if (Buf && Buf->getValueType() != T) {
        error("a compute program has one structured buffer");
        continue;
      }
      if (!Buf) {
        std::string Name = "items";
        if (auto *Str = dyn_cast<GlobalVariable>(
                II->getArgOperand(II->arg_size() - 1)->stripPointerCasts()))
          if (auto *CDA =
                  dyn_cast_or_null<ConstantDataArray>(Str->getInitializer()))
            if (CDA->isCString())
              Name = CDA->getAsCString().str();
        Buf = new GlobalVariable(M, T, false, GlobalValue::ExternalLinkage,
                                 nullptr, Name, nullptr,
                                 GlobalValue::NotThreadLocal, VUAS::Items);
        if (Memory)
          Buf->setMetadata(
              "vu.memory",
              Arg(1) ? MDNode::get(Ctx, ConstantAsMetadata::get(
                                            ConstantInt::get(
                                                Type::getInt32Ty(Ctx), Arg(1))))
                     : MDNode::get(Ctx, {}));
      }
      Handles[II] = Buf;
    }
  for (Function &F : M)
    for (Instruction &I : make_early_inc_range(instructions(F))) {
      auto *II = dyn_cast<IntrinsicInst>(&I);
      if (!II)
        continue;
      IRBuilder<> B(II);
      Value *R = nullptr;
      switch (II->getIntrinsicID()) {
      case Intrinsic::spv_resource_getpointer: {
        IntrinsicInst *H = getHandle(II->getArgOperand(0));
        GlobalVariable *Buf = H ? Handles.lookup(H) : nullptr;
        if (!Buf) {
          error("a resource that is not the items");
          continue;
        }
        R = B.CreateAddrSpaceCast(
            B.CreateGEP(Buf->getValueType(), Buf,
                        {B.getInt16(0), II->getArgOperand(1)}),
            II->getType());
        break;
      }
      case Intrinsic::spv_resource_getdimensions_x:
        R = B.CreateZExtOrTrunc(
            B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_item_count, {}),
            II->getType());
        break;
      case Intrinsic::spv_thread_id: {
        // SV_DispatchThreadID: the item; the VU has one thread.
        auto *Dim = dyn_cast<ConstantInt>(II->getArgOperand(0));
        if (Dim && Dim->isZero())
          R = B.CreateZExtOrTrunc(
              B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_item_index, {}),
              II->getType());
        else
          R = ConstantInt::get(II->getType(), 0);
        break;
      }
      default:
        continue;
      }
      II->replaceAllUsesWith(R);
      II->eraseFromParent();
    }
  for (IntrinsicInst *II : Dead) {
    II->replaceAllUsesWith(PoisonValue::get(II->getType()));
    II->eraseFromParent();
  }
}

static Value *getDot(IRBuilder<> &B, Value *X, Value *Y) {
  auto *VT = cast<FixedVectorType>(X->getType());
  Value *P = B.CreateFMul(X, Y);
  Value *S = B.CreateExtractElement(P, uint64_t(0));
  for (unsigned I = 1, E = VT->getNumElements(); I != E; ++I)
    S = B.CreateFAdd(S, B.CreateExtractElement(P, I));
  return S;
}

/// Column-major R x K times K x C: column j of the result is the sum over k
/// of column k of A times B[k][j].
static Value *getMatrixMultiply(IRBuilder<> &B, IntrinsicInst *II) {
  Value *A = II->getArgOperand(0), *Bm = II->getArgOperand(1);
  unsigned R = cast<ConstantInt>(II->getArgOperand(2))->getZExtValue();
  unsigned K = cast<ConstantInt>(II->getArgOperand(3))->getZExtValue();
  unsigned C = cast<ConstantInt>(II->getArgOperand(4))->getZExtValue();
  auto Column = [&](Value *M, unsigned Rows, unsigned J) -> Value * {
    if (Rows == 1)
      return B.CreateExtractElement(M, J);
    SmallVector<int, 4> Mask;
    for (unsigned I = 0; I != Rows; ++I)
      Mask.push_back(J * Rows + I);
    return B.CreateShuffleVector(M, Mask);
  };
  // The products are summed without reassociation, so a vertex transform
  // gives the same bits whatever the code around it: first the columns with
  // a constant factor, then the others in order. With w = 1 that is
  // m3 + m0 * x + m1 * y + m2 * z, which ACC computes as MULAw, MADDAx,
  // MADDAy, MADDz: the loaded vertex is three steps from the result.
  FastMathFlags SumFMF = B.getFastMathFlags();
  SumFMF.setAllowReassoc(false);
  Value *Res = PoisonValue::get(II->getType());
  for (unsigned J = 0; J != C; ++J) {
    SmallVector<unsigned, 4> Order;
    for (unsigned KI = 0; KI != K; ++KI)
      if (isa_and_nonnull<Constant>(findScalarElement(Bm, J * K + KI)))
        Order.push_back(KI);
    for (unsigned KI = 0; KI != K; ++KI)
      if (!is_contained(Order, KI))
        Order.push_back(KI);
    Value *Sum = nullptr;
    for (unsigned KI : Order) {
      Value *S = B.CreateExtractElement(Bm, J * K + KI);
      Value *ColK = Column(A, R, KI);
      if (R > 1)
        S = B.CreateVectorSplat(R, S);
      Value *P = B.CreateFMul(ColK, S);
      Sum = Sum ? B.CreateFAddFMF(Sum, P, SumFMF) : P;
    }
    for (unsigned I = 0; I != R; ++I)
      Res = B.CreateInsertElement(
          Res, R > 1 ? B.CreateExtractElement(Sum, I) : Sum, J * R + I);
  }
  return Res;
}

void Adapter::lowerIntrinsics() {
  for (Function &F : M)
    for (Instruction &I : make_early_inc_range(instructions(F))) {
      auto *II = dyn_cast<IntrinsicInst>(&I);
      if (!II)
        continue;
      IRBuilder<> B(II);
      B.setFastMathFlags(isa<FPMathOperator>(II) ? II->getFastMathFlags()
                                                 : FastMathFlags());
      Type *T = II->getType();
      auto Arg = [&](unsigned N) { return II->getArgOperand(N); };
      auto Splat = [&](double C) { return ConstantFP::get(T, C); };
      Value *R = nullptr;
      switch (II->getIntrinsicID()) {
      case Intrinsic::spv_fdot:
        R = getDot(B, Arg(0), Arg(1));
        break;
      case Intrinsic::spv_length:
        R = Arg(0)->getType()->isVectorTy()
                ? B.CreateUnaryIntrinsic(Intrinsic::sqrt,
                                         getDot(B, Arg(0), Arg(0)))
                : B.CreateUnaryIntrinsic(Intrinsic::fabs, Arg(0));
        break;
      case Intrinsic::spv_distance: {
        Value *D = B.CreateFSub(Arg(0), Arg(1));
        R = D->getType()->isVectorTy()
                ? B.CreateUnaryIntrinsic(Intrinsic::sqrt, getDot(B, D, D))
                : B.CreateUnaryIntrinsic(Intrinsic::fabs, D);
        break;
      }
      case Intrinsic::spv_normalize: {
        Value *X = Arg(0);
        if (!X->getType()->isVectorTy()) {
          R = Splat(1.0);
          break;
        }
        Value *L = B.CreateUnaryIntrinsic(Intrinsic::sqrt, getDot(B, X, X));
        Value *Inv = B.CreateFDiv(ConstantFP::get(L->getType(), 1.0), L);
        R = B.CreateFMul(
            X, B.CreateVectorSplat(cast<FixedVectorType>(T)->getNumElements(),
                                   Inv));
        break;
      }
      case Intrinsic::spv_frac:
        R = B.CreateFSub(Arg(0),
                         B.CreateUnaryIntrinsic(Intrinsic::floor, Arg(0)));
        break;
      case Intrinsic::spv_rsqrt:
        R = B.CreateFDiv(Splat(1.0),
                         B.CreateUnaryIntrinsic(Intrinsic::sqrt, Arg(0)));
        break;
      case Intrinsic::spv_saturate:
        R = B.CreateBinaryIntrinsic(
            Intrinsic::minnum,
            B.CreateBinaryIntrinsic(Intrinsic::maxnum, Arg(0), Splat(0.0)),
            Splat(1.0));
        break;
      case Intrinsic::spv_nclamp:
        R = B.CreateBinaryIntrinsic(
            Intrinsic::minnum,
            B.CreateBinaryIntrinsic(Intrinsic::maxnum, Arg(0), Arg(1)), Arg(2));
        break;
      case Intrinsic::spv_smoothstep: {
        // t = saturate((x - a) / (b - a)); t * t * (3 - 2 t)
        Value *TT = B.CreateFDiv(B.CreateFSub(Arg(2), Arg(0)),
                                 B.CreateFSub(Arg(1), Arg(0)));
        TT = B.CreateBinaryIntrinsic(
            Intrinsic::minnum,
            B.CreateBinaryIntrinsic(Intrinsic::maxnum, TT, Splat(0.0)),
            Splat(1.0));
        R = B.CreateFMul(
            B.CreateFMul(TT, TT),
            B.CreateFSub(Splat(3.0), B.CreateFMul(Splat(2.0), TT)));
        break;
      }
      case Intrinsic::spv_sign: {
        // An integer: (x > 0) - (x < 0)
        Value *X = Arg(0);
        Type *FT = X->getType();
        Value *Zero = ConstantFP::get(FT, 0.0);
        Value *P = B.CreateSelect(B.CreateFCmpOGT(X, Zero),
                                  ConstantFP::get(FT, 1.0), Zero);
        Value *N = B.CreateSelect(B.CreateFCmpOLT(X, Zero),
                                  ConstantFP::get(FT, 1.0), Zero);
        R = B.CreateFPToSI(B.CreateFSub(P, N), T);
        break;
      }
      case Intrinsic::spv_lerp:
        R = B.CreateFAdd(Arg(0),
                         B.CreateFMul(B.CreateFSub(Arg(1), Arg(0)), Arg(2)));
        break;
      case Intrinsic::spv_degrees:
        R = B.CreateFMul(Arg(0), Splat(180.0 / numbers::pi));
        break;
      case Intrinsic::spv_radians:
        R = B.CreateFMul(Arg(0), Splat(numbers::pi / 180.0));
        break;
      case Intrinsic::spv_any:
      case Intrinsic::spv_all: {
        // Of the fields of a vector of booleans (or of numbers: != 0).
        Value *X = Arg(0);
        bool Any = II->getIntrinsicID() == Intrinsic::spv_any;
        auto Bool = [&](Value *E) -> Value * {
          if (E->getType()->isIntegerTy(1))
            return E;
          if (E->getType()->isFloatingPointTy())
            return B.CreateFCmpUNE(E, ConstantFP::get(E->getType(), 0.0));
          return B.CreateICmpNE(E, ConstantInt::get(E->getType(), 0));
        };
        auto *VT = dyn_cast<FixedVectorType>(X->getType());
        if (!VT) {
          R = Bool(X);
        } else {
          // A comparison of vectors becomes comparisons of their fields.
          auto *Cmp = dyn_cast<CmpInst>(X);
          for (unsigned K = 0, E = VT->getNumElements(); K != E; ++K) {
            Value *Elt;
            if (Cmp)
              Elt = B.CreateCmp(Cmp->getPredicate(),
                                B.CreateExtractElement(Cmp->getOperand(0), K),
                                B.CreateExtractElement(Cmp->getOperand(1), K));
            else
              Elt = Bool(B.CreateExtractElement(X, K));
            R = !R ? Elt : Any ? B.CreateOr(R, Elt) : B.CreateAnd(R, Elt);
          }
        }
        if (R->getType() != T)
          R = B.CreateZExt(R, T);
        break;
      }
      case Intrinsic::matrix_multiply:
        R = getMatrixMultiply(B, II);
        break;
      case Intrinsic::matrix_transpose: {
        // Both in columns: field I of column J is field J of column I.
        unsigned Rows = cast<ConstantInt>(Arg(1))->getZExtValue();
        unsigned Cols = cast<ConstantInt>(Arg(2))->getZExtValue();
        SmallVector<int, 16> Mask;
        for (unsigned J = 0; J != Rows; ++J)
          for (unsigned I = 0; I != Cols; ++I)
            Mask.push_back(I * Rows + J);
        R = B.CreateShuffleVector(Arg(0), Mask);
        break;
      }
      default:
        if (II->getIntrinsicID() != Intrinsic::not_intrinsic &&
            II->getCalledFunction()->getName().starts_with("llvm.spv.")) {
          error("unsupported HLSL intrinsic " +
                II->getCalledFunction()->getName());
          II->replaceAllUsesWith(PoisonValue::get(T));
          II->eraseFromParent();
        }
        continue;
      }
      II->replaceAllUsesWith(R);
      II->eraseFromParent();
    }
}

/// The name of the VU function \p F: <name> of vu::__<name> (mangled
/// _ZN2vu<length>__<name>...), or empty.
static StringRef getVUFunction(const Function &F) {
  StringRef N = F.getName();
  if (!F.isDeclaration() || !N.consume_front("_ZN2vu"))
    return "";
  unsigned Len;
  if (N.consumeInteger(10, Len) || N.size() < Len)
    return "";
  N = N.take_front(Len);
  return N.consume_front("__") ? N : "";
}

/// The functions of a program that does its own buffers and packets.
static Intrinsic::ID getControlIntrinsic(StringRef Name, unsigned NumArgs) {
  Intrinsic::ID ID = StringSwitch<Intrinsic::ID>(Name)
                         .Case("xtop", Intrinsic::vu_xtop)
                         .Case("xitop", Intrinsic::vu_xitop)
                         .Case("xgkick", Intrinsic::vu_xgkick)
                         .Case("yield", Intrinsic::vu_yield)
                         .Default(Intrinsic::not_intrinsic);
  return NumArgs == (ID == Intrinsic::vu_xgkick) ? ID
                                                 : Intrinsic::not_intrinsic;
}

void Adapter::lowerVUFunctions() {
  if (none_of(M, [](const Function &F) {
        return !getVUFunction(F).empty() && !F.use_empty();
      }))
    return;
  // vu.hlsli's functions around them are inlined into the entry first, where
  // their operands are known (a constant mask), and into the noinline functions
  // that it calls, which stay functions (VUEntryLowering). The copies in
  // vu.hlsli's own functions are left; those are not used, and go away.
  SmallVector<Function *, 4> Programs(ArrayRef<Function *>{Entries});
  for (bool Changed = true; Changed;) {
    Changed = false;
    SmallVector<CallBase *, 8> Calls;
    for (unsigned K = 0; K != Programs.size(); ++K)
      for (Instruction &I : instructions(Programs[K]))
        if (auto *CB = dyn_cast<CallBase>(&I))
          if (Function *Callee = CB->getCalledFunction();
              Callee && !Callee->isDeclaration()) {
            if (!Callee->hasFnAttribute(Attribute::NoInline))
              Calls.push_back(CB);
            else if (!is_contained(Programs, Callee))
              Programs.push_back(Callee);
          }
    for (CallBase *CB : Calls) {
      InlineFunctionInfo IFI;
      Changed |= InlineFunction(*CB, IFI).isSuccess();
    }
  }
  for (Function &F : make_early_inc_range(M)) {
    StringRef Name = getVUFunction(F);
    if (Name.empty())
      continue;
    for (User *U : make_early_inc_range(F.users())) {
      auto *CI = dyn_cast<CallInst>(U);
      if (!CI || CI->getCalledFunction() != &F ||
          !is_contained(Programs, CI->getFunction()))
        continue;
      IRBuilder<> B(CI);
      Type *F4 = FixedVectorType::get(B.getFloatTy(), 4);
      // A float vector of 1 to 4 fields as the fields of a VU vector.
      auto Vec4 = [&](Value *V) -> Value * {
        auto *VT = dyn_cast<FixedVectorType>(V->getType());
        if (!VT)
          return B.CreateInsertElement(PoisonValue::get(F4), V, uint64_t(0));
        SmallVector<int, 4> Mask;
        for (unsigned K = 0; K != 4; ++K)
          Mask.push_back(K < VT->getNumElements() ? int(K) : PoisonMaskElem);
        return B.CreateShuffleVector(V, Mask);
      };
      Value *R = nullptr;
      if (Name == "clip" && CI->arg_size() == 2) {
        // clip(float3 v, float w): w is read from field w.
        B.CreateIntrinsic(
            Intrinsic::vu_clip, {},
            {Vec4(CI->getArgOperand(0)),
             B.CreateInsertElement(PoisonValue::get(F4), CI->getArgOperand(1),
                                   uint64_t(3))});
      } else if (Name == "fcand" && CI->arg_size() == 1) {
        auto *Mask = dyn_cast<ConstantInt>(CI->getArgOperand(0));
        if (!Mask || !isUInt<24>(Mask->getZExtValue())) {
          error("vu::clipped: the mask is a 24-bit constant");
          R = PoisonValue::get(CI->getType());
        } else {
          R = B.CreateZExt(
              B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_fcand,
                                {B.getInt32(Mask->getZExtValue())}),
              CI->getType());
        }
      } else if (Name == "fcor" && CI->arg_size() == 1) {
        // vu::clipped_all(mask): FCOR is 1 when the flags and its mask
        // together have every bit set.
        auto *Mask = dyn_cast<ConstantInt>(CI->getArgOperand(0));
        if (!Mask || !isUInt<24>(Mask->getZExtValue())) {
          error("vu::clipped_all: the mask is a 24-bit constant");
          R = PoisonValue::get(CI->getType());
        } else {
          R = B.CreateZExt(
              B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_fcor,
                                {B.getInt32(~Mask->getZExtValue() & 0xFFFFFF)}),
              CI->getType());
        }
      } else if (Name == "fcget" && CI->arg_size() == 0) {
        R = B.CreateZExt(
            B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_fcget, {}),
            CI->getType());
      } else if (Name == "viewport" && CI->arg_size() == 3) {
        // vu::viewport(p, scale, move): see Viewport.
        FastMathFlags FMF;
        FMF.setFast();
        B.setFastMathFlags(FMF);
        R = Viewport{B, CI->getArgOperand(1), CI->getArgOperand(2)}.apply(
            CI->getArgOperand(0));
      } else if (Name == "small" && CI->arg_size() == 1) {
        // vu::small(v): 8- or 16-bit fields that UNPACK made 32 bits of.
        makeSignedConversions(CI);
        R = CI->getArgOperand(0);
      } else if (Name == "any_w" && CI->arg_size() == 1) {
        // vu::any_w(v): nothing reads w, so nothing computes it.
        R = B.CreateShuffleVector(CI->getArgOperand(0),
                                  {0, 1, 2, PoisonMaskElem});
      } else if (Name == "uniforms_at" && CI->arg_size() == 1) {
        B.CreateIntrinsic(
            Intrinsic::vu_uniforms_at, {},
            {B.CreateZExtOrTrunc(CI->getArgOperand(0), B.getInt16Ty())});
      } else if (Intrinsic::ID ID = getControlIntrinsic(Name, CI->arg_size())) {
        if (ID != Intrinsic::vu_xitop && !CPU.empty() && CPU != "vu1") {
          error("vu::" + Name + " is for VU1");
          R = CI->getType()->isVoidTy() ? nullptr
                                        : PoisonValue::get(CI->getType());
        } else if (ID == Intrinsic::vu_xgkick) {
          B.CreateIntrinsic(
              ID, {},
              {B.CreateZExtOrTrunc(CI->getArgOperand(0), B.getInt16Ty())});
        } else if (ID == Intrinsic::vu_yield) {
          B.CreateIntrinsic(ID, ArrayRef<Type *>(), ArrayRef<Value *>());
        } else {
          R = B.CreateZExt(B.CreateIntrinsic(B.getInt16Ty(), ID, {}),
                           CI->getType());
        }
      } else {
        error("unknown VU function vu::__" + Name);
        R = CI->getType()->isVoidTy() ? nullptr
                                      : PoisonValue::get(CI->getType());
      }
      if (R)
        CI->replaceAllUsesWith(R);
      CI->eraseFromParent();
    }
    if (F.use_empty())
      F.eraseFromParent();
  }
}

void Adapter::collectEntries() {
  SmallVector<Function *, 2> VertexEntries;
  for (Function &F : M) {
    Attribute S = F.getFnAttribute("hlsl.shader");
    if (!S.isValid() || F.isDeclaration())
      continue;
    StringRef Stage = S.getValueAsString();
    if (Stage == "vertex") {
      VertexEntries.push_back(&F);
    } else if (Stage == "compute") {
      Entries.push_back(&F);
    } else {
      Entry = &F;
      error("a VU program is a compute shader, not " + Stage);
      return;
    }
  }
  if (Entries.empty()) {
    if (!VertexEntries.empty()) {
      Entry = VertexEntries[0];
      error("a vertex shader is a function that a compute shader over VU "
            "memory calls for each vertex: the module has none");
    }
    return;
  }
  Entry = Entries[0];
  // clang's entry for a vertex shader, which reads its inputs and writes its
  // outputs, goes away.
  for (Function *F : VertexEntries)
    F->eraseFromParent();
  for (GlobalVariable &GV : make_early_inc_range(M.globals()))
    if (GV.getAddressSpace() == SPVInput || GV.getAddressSpace() == SPVOutput) {
      GV.removeDeadConstantUsers();
      if (GV.use_empty())
        GV.eraseFromParent();
    }
}

bool Adapter::run() {
  collectEntries();
  if (Failed)
    return true;
  if (!Entry)
    return false;

  // Layouts are computed with clang's data layout, then the module becomes a
  // VU module.
  DataLayout SrcDL = M.getDataLayout();
  M.setTargetTriple(Triple("vu"));
  M.setDataLayout(Triple("vu").computeDataLayout());

  dropConvergence();
  lowerCBuffers(SrcDL);
  lowerStatics(SrcDL);
  lowerResources();
  lowerIntrinsics();
  lowerVUFunctions();

  for (Function *F : Entries) {
    F->removeFnAttr("hlsl.shader");
    F->removeFnAttr("hlsl.numthreads");
    F->addFnAttr("vu-entry", "compute");
    F->addFnAttr("vu-header-prefix", HeaderPrefix);
  }
  if (SpillQW)
    for (Function &F : M)
      if (!F.isDeclaration())
        F.addFnAttr("vu-spill-qw", utostr(SpillQW));
  for (Function &F : M) {
    if (F.isDeclaration())
      continue;
    // The other functions are inlined into the entry, or called by it
    // (VUEntryLowering).
    if (!is_contained(Entries, &F)) {
      F.setLinkage(GlobalValue::InternalLinkage);
      F.addFnAttr(VU::StructLayoutAttr, SrcDL.getStringRepresentation());
    }
    F.removeFnAttr("target-cpu");
    F.removeFnAttr("target-features");
    if (!CPU.empty())
      F.addFnAttr("target-cpu", CPU);
  }
  // clang's helpers (handles, strings) that are left.
  for (GlobalVariable &GV : make_early_inc_range(M.globals())) {
    GV.removeDeadConstantUsers();
    if (GV.use_empty() && !GV.getName().starts_with("llvm.") &&
        (GV.hasLocalLinkage() || GV.isDeclaration()))
      GV.eraseFromParent();
  }
  if (GlobalVariable *Used = M.getGlobalVariable("llvm.compiler.used"))
    Used->eraseFromParent();
  return true;
}

namespace {
class VUHLSLAdapterLegacy : public ModulePass {
public:
  static char ID;
  VUHLSLAdapterLegacy() : ModulePass(ID) {}
  StringRef getPassName() const override { return "VU HLSL adapter"; }
  bool runOnModule(Module &M) override { return Adapter(M).run(); }
};
} // namespace

char VUHLSLAdapterLegacy::ID = 0;

INITIALIZE_PASS(VUHLSLAdapterLegacy, DEBUG_TYPE, "VU HLSL adapter", false,
                false)

ModulePass *llvm::createVUHLSLAdapterPass() {
  return new VUHLSLAdapterLegacy();
}

PreservedAnalyses VUHLSLAdapterPass::run(Module &M, ModuleAnalysisManager &) {
  return Adapter(M).run() ? PreservedAnalyses::none()
                          : PreservedAnalyses::all();
}
