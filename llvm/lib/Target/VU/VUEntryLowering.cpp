//===-- VUEntryLowering.cpp - Micro programs from entry functions ---------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// A frontend describes a micro program as an entry function and globals; this
// pass lays out VU data memory, builds the loop over the items of a batch and
// writes a C header with the layout for the EE (see VUEntryABI.md):
//
//   define void @k() "vu-entry"="compute"
//
// with the code for one item, or for the whole program (without
// llvm.vu.item.index). The globals it uses, by address space:
//
//   1 uniform  !vu.uniform !{i32 byte offset}     after the item count
//   4 items    [0 x T]                            the batch of a kernel, or
//              !vu.memory                         VU data memory itself
//   5 private  per item; !vu.carry keeps the value from item to item
//   6 const    [n x <4 x i32>]                    a constant table
//
// The functions that the code calls are inlined, but for those that are
// noinline: these stay functions, one copy for all calls and programs of the
// module, called with BAL (getCallee). They can use VU memory and the constant
// tables; what else they need are arguments, which go in registers.
//
// A program over VU memory does its own buffers, batches and GIF packets; the
// program around a vertex shader is one (maxsdk's tools/vushell.py writes it).
//
//===----------------------------------------------------------------------===//

#include "VU.h"
#include "llvm/ADT/StringExtras.h"
#include "llvm/IR/DiagnosticInfo.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/IntrinsicsVU.h"
#include "llvm/IR/MDBuilder.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/PassManager.h"
#include "llvm/IR/ReplaceConstant.h"
#include "llvm/Pass.h"
#include "llvm/Transforms/Utils/BasicBlockUtils.h"
#include "llvm/Transforms/Utils/Cloning.h"
#include "llvm/Transforms/Utils/ModuleUtils.h"
#include "llvm/Transforms/Utils/PromoteMemToReg.h"

using namespace llvm;

#define DEBUG_TYPE "vu-entry-lowering"

namespace {
/// A global of the program and its place.
struct Slot {
  GlobalVariable *GV;
  unsigned Bytes = 0;
  uint64_t Offset = 0; // uniforms: bytes from the start of the block
};

/// What the programs and functions of a module have in common.
struct ProgramInfo {
  unsigned NumEntries = 1;
  bool HasCallees = false;
  /// The uniforms are where a program places them (llvm.vu.uniforms.at).
  bool UniformsPlaced = false;
};

class EntryLowering {
  Module &M;
  Function &F;
  LLVMContext &Ctx;
  const DataLayout &DL;
  /// The entry's number of Info.NumEntries compute programs over VU data
  /// memory.
  unsigned Number;
  const ProgramInfo &Info;
  bool IsCallee;
  SmallVector<Slot, 8> Uniforms;
  GlobalVariable *Items = nullptr;
  /// VU data memory, register 0 (null) or a view of it: Items is one of them.
  SmallVector<GlobalVariable *, 4> Views;
  SmallVector<GlobalVariable *, 4> Privates;
  SmallVector<GlobalVariable *, 4> Consts; // constant tables (VUAS::Const)
  std::string Up, Prefix;
  bool Failed = false;

  void error(const Twine &Msg) {
    Ctx.diagnose(DiagnosticInfoUnsupported(F, "VU: " + Msg));
    Failed = true;
  }
  void collectGlobals();
  bool usedInF(GlobalVariable &GV);
  Value *placeUniforms(BasicBlock *Entry);
  Value *qwPointer(IRBuilder<> &B, GlobalVariable *GV, Value *QW,
                   uint64_t ByteOffset = 0);
  void replaceGlobal(GlobalVariable *GV, Value *Ptr);
  void hoistToEntry(BasicBlock *Entry);
  void addAliasScopes(ArrayRef<Instruction *> In, ArrayRef<Instruction *> Out);
  void addViewScopes(ArrayRef<SmallVector<Instruction *, 16>> Accesses);

public:
  EntryLowering(Module &M, Function &F, unsigned Number,
                const ProgramInfo &Info)
      : M(M), F(F), Ctx(M.getContext()), DL(M.getDataLayout()), Number(Number),
        Info(Info), IsCallee(VU::isCallee(F)) {}
  bool run(std::string &Header);
  bool failed() const { return Failed; }
};
} // namespace

static bool staysFunction(const Function *Callee) {
  return VU::isCallee(*Callee) || Callee->hasFnAttribute(Attribute::NoInline);
}

/// Inlines the calls in \p F, but for those of noinline functions.
static void inlineCalls(Function &F) {
  for (bool Changed = true; Changed;) {
    Changed = false;
    SmallVector<CallBase *, 8> Calls;
    for (Instruction &I : instructions(F))
      if (auto *CB = dyn_cast<CallBase>(&I))
        if (Function *Callee = CB->getCalledFunction();
            Callee && !Callee->isDeclaration() && !staysFunction(Callee))
          Calls.push_back(CB);
    for (CallBase *CB : Calls) {
      InlineFunctionInfo IFI;
      if (InlineFunction(*CB, IFI).isSuccess())
        Changed = true;
    }
  }
}

bool EntryLowering::usedInF(GlobalVariable &GV) {
  for (User *U : GV.users())
    if (auto *I = dyn_cast<Instruction>(U); I && I->getFunction() == &F)
      return true;
  return false;
}

static std::optional<uint64_t> getMDInt(MDNode *N, unsigned I) {
  if (!N || N->getNumOperands() <= I)
    return std::nullopt;
  if (auto *C = mdconst::dyn_extract<ConstantInt>(N->getOperand(I)))
    return C->getZExtValue();
  return std::nullopt;
}

void EntryLowering::collectGlobals() {
  SmallVector<Constant *, 8> Used;
  for (GlobalVariable &GV : M.globals())
    if (GV.getAddressSpace() >= VUAS::Uniform &&
        GV.getAddressSpace() <= VUAS::Const)
      Used.push_back(&GV);
  // Constant expressions on the globals become instructions in F, so that
  // each use can take the address that this pass computes.
  convertUsersOfConstantsToInstructions(Used, &F);

  for (GlobalVariable &GV : M.globals()) {
    unsigned AS = GV.getAddressSpace();
    if (AS < VUAS::Uniform || AS > VUAS::Const)
      continue;
    // The programs of one module have one layout of uniforms and constant
    // tables, whichever of them each uses.
    if (!usedInF(GV) &&
        ((Info.NumEntries == 1 && !Info.HasCallees) || (AS != VUAS::Uniform && AS != VUAS::Const)))
      continue;
    Slot S{&GV};
    std::string Name = GV.getName().str();
    switch (AS) {
    case VUAS::Uniform: {
      std::optional<uint64_t> Off = getMDInt(GV.getMetadata("vu.uniform"), 0);
      if (!Off) {
        error("uniform " + Name + " has no !vu.uniform offset");
        continue;
      }
      S.Offset = *Off;
      S.Bytes = DL.getTypeAllocSize(GV.getValueType());
      Uniforms.push_back(S);
      break;
    }
    case VUAS::Items:
      if (Items && !(Items->getMetadata("vu.memory") &&
                     GV.getMetadata("vu.memory")))
        error("a compute program has one array of items");
      Items = &GV;
      Views.push_back(&GV);
      break;
    case VUAS::Private:
      Privates.push_back(&GV);
      break;
    case VUAS::Const:
      Consts.push_back(&GV);
      break;
    default:
      error("global " + Name + " is in an unknown address space");
      break;
    }
  }
  llvm::sort(Uniforms,
             [](const Slot &A, const Slot &B) { return A.Offset < B.Offset; });
}

/// The byte address of quadword \p QW plus \p ByteOffset, as a pointer in
/// the address space of \p GV. The scale of 16 is taken off again by
/// VULowerMemory.
Value *EntryLowering::qwPointer(IRBuilder<> &B, GlobalVariable *GV, Value *QW,
                                uint64_t ByteOffset) {
  Value *Bytes = B.CreateShl(QW, 4);
  if (ByteOffset)
    Bytes = B.CreateAdd(Bytes, B.getInt16(ByteOffset));
  return B.CreateIntToPtr(Bytes, GV->getType());
}

/// The loads and stores through \p Old (also through casts and address
/// arithmetic) go through \p New, which may be in another address space.
static void retargetPointer(Value *Old, Value *New, const Function &F) {
  for (Use &U : make_early_inc_range(Old->uses())) {
    User *Usr = U.getUser();
    // A global may be used by another entry of the module, too.
    if (auto *I = dyn_cast<Instruction>(Usr); !I || I->getFunction() != &F)
      continue;
    if (isa<LoadInst>(Usr) || (isa<StoreInst>(Usr) && U.getOperandNo() == 1)) {
      U.set(New);
    } else if (auto *C = dyn_cast<AddrSpaceCastInst>(Usr)) {
      retargetPointer(C, New, F);
      if (C->use_empty())
        C->eraseFromParent();
    } else if (auto *G = dyn_cast<GetElementPtrInst>(Usr)) {
      IRBuilder<> B(G);
      SmallVector<Value *, 4> Idx(G->indices());
      Value *NG = B.CreateGEP(G->getSourceElementType(), New, Idx);
      retargetPointer(G, NG, F);
      if (G->use_empty())
        G->eraseFromParent();
    }
  }
}

void EntryLowering::replaceGlobal(GlobalVariable *GV, Value *Ptr) {
  for (Use &U : make_early_inc_range(GV->uses()))
    if (auto *I = dyn_cast<Instruction>(U.getUser());
        I && I->getFunction() == &F)
      U.set(Ptr);
}

/// Moves the loads from uniforms, and the address arithmetic for them, out of
/// the loop: uniforms are not written by the program.
void EntryLowering::hoistToEntry(BasicBlock *Entry) {
  SmallPtrSet<Value *, 16> Invariant;
  for (Instruction &I : *Entry)
    Invariant.insert(&I);
  std::function<bool(Value *)> Hoist = [&](Value *V) -> bool {
    if (isa<Constant>(V) || isa<Argument>(V) || Invariant.count(V))
      return true;
    auto *I = dyn_cast<Instruction>(V);
    if (!I || isa<PHINode>(I) || I->mayHaveSideEffects() ||
        (I->mayReadFromMemory() && !isa<LoadInst>(I)))
      return false;
    for (Value *Op : I->operands())
      if (!Hoist(Op))
        return false;
    I->moveBefore(Entry->getTerminator()->getIterator());
    Invariant.insert(I);
    return true;
  };
  SmallVector<LoadInst *, 16> Loads;
  for (BasicBlock &BB : F)
    if (&BB != Entry)
      for (Instruction &I : BB)
        if (auto *LI = dyn_cast<LoadInst>(&I);
            LI && LI->hasMetadata("vu.uniform.load"))
          Loads.push_back(LI);
  for (LoadInst *LI : Loads)
    Hoist(LI);
  for (LoadInst *LI : Loads)
    LI->setMetadata("vu.uniform.load", nullptr);
}

/// Adds every load and store in \p F through the global \p GV, also through
/// address arithmetic on it, to \p Accesses. Before the global is replaced by
/// its address, which can be a constant: the users of null are not known.
static void collectAccesses(GlobalVariable *GV, const Function &F,
                            SmallVectorImpl<Instruction *> &Accesses) {
  SmallVector<Value *, 8> Work{GV};
  SmallPtrSet<Value *, 16> Seen;
  while (!Work.empty()) {
    Value *V = Work.pop_back_val();
    if (!Seen.insert(V).second)
      continue;
    for (User *U : V->users()) {
      if (isa<GetElementPtrInst, BitCastInst, AddrSpaceCastInst>(U))
        Work.push_back(U);
      else if (auto *I = dyn_cast<Instruction>(U);
               I && I->getFunction() == &F && isa<LoadInst, StoreInst>(I))
        Accesses.push_back(I);
    }
  }
}

/// Each view of VU data memory in a scope of its own, noalias to the others:
/// the program promises that they have no quadword in common.
void EntryLowering::addViewScopes(
    ArrayRef<SmallVector<Instruction *, 16>> Accesses) {
  if (Accesses.size() < 2)
    return;
  MDBuilder MDB(Ctx);
  MDNode *Domain = MDB.createAnonymousAliasScopeDomain(F.getName());
  SmallVector<Metadata *, 4> Scopes;
  for (size_t K = 0; K != Accesses.size(); ++K)
    Scopes.push_back(MDB.createAnonymousAliasScope(Domain, "view"));
  for (auto [K, List] : enumerate(Accesses)) {
    SmallVector<Metadata *, 4> Others(Scopes);
    Others.erase(Others.begin() + K);
    MDNode *Scope = MDNode::get(Ctx, {Scopes[K]});
    MDNode *NoAlias = MDNode::get(Ctx, Others);
    for (Instruction *I : List) {
      I->setMetadata(LLVMContext::MD_alias_scope,
                     MDNode::concatenate(
                         I->getMetadata(LLVMContext::MD_alias_scope), Scope));
      I->setMetadata(LLVMContext::MD_noalias,
                     MDNode::concatenate(
                         I->getMetadata(LLVMContext::MD_noalias), NoAlias));
    }
  }
}

/// The uniforms are not written: alias scopes tell the pipeliner that their
/// loads can pass the stores of the items (\p Out, read and written).
void EntryLowering::addAliasScopes(ArrayRef<Instruction *> In,
                                   ArrayRef<Instruction *> Out) {
  MDBuilder MDB(Ctx);
  MDNode *Domain = MDB.createAnonymousAliasScopeDomain(F.getName());
  MDNode *InScope = MDB.createAnonymousAliasScope(Domain, "in");
  MDNode *OutScope = MDB.createAnonymousAliasScope(Domain, "out");
  MDNode *InList = MDNode::get(Ctx, {InScope});
  MDNode *OutList = MDNode::get(Ctx, {OutScope});
  auto Tag = [&](Instruction *I, MDNode *Scope, MDNode *NoAlias) {
    I->setMetadata(LLVMContext::MD_alias_scope,
                   MDNode::concatenate(
                       I->getMetadata(LLVMContext::MD_alias_scope), Scope));
    I->setMetadata(
        LLVMContext::MD_noalias,
        MDNode::concatenate(I->getMetadata(LLVMContext::MD_noalias), NoAlias));
  };
  for (Instruction *I : In)
    Tag(I, InList, OutList);
  for (Instruction *I : Out)
    Tag(I, OutList, InList);
}

/// The HLSL name of a static, from clang's name for it (_ZL5norms: norms).
static StringRef sourceName(StringRef S) {
  if (S.consume_front("_ZL")) {
    unsigned Len;
    if (!S.consumeInteger(10, Len) && Len <= S.size())
      return S.take_front(Len);
  }
  return S;
}

static std::string upper(StringRef S) {
  std::string R;
  for (char C : S)
    R += isAlnum(C) ? toUpper(C) : '_';
  return R;
}

/// A program of the module is one over VU memory.
static bool hasMemory(const Module &M) {
  return any_of(M.globals(), [](const GlobalVariable &GV) {
    return GV.getAddressSpace() == VUAS::Items && GV.getMetadata("vu.memory");
  });
}

bool EntryLowering::run(std::string &Header) {
  collectGlobals();
  if (IsCallee) {
    if (!Privates.empty())
      error("a function that is called cannot use the static " +
            Privates[0]->getName() + ": pass it as an argument");
    if (Info.UniformsPlaced &&
        any_of(Uniforms, [&](const Slot &S) { return usedInF(*S.GV); }))
      error("a function that is called cannot use the uniforms, which the "
            "program places: pass them as arguments");
  }
  if (Failed)
    return true;
  Up = upper(F.getName());
  Prefix = F.getFnAttribute("vu-header-prefix").isValid()
               ? F.getFnAttribute("vu-header-prefix").getValueAsString().str()
               : "VU_";
  std::string P = Prefix + Up + "_";
  raw_string_ostream H(Header);

  uint64_t UniBytes = 0;
  for (const Slot &S : Uniforms)
    UniBytes = std::max(UniBytes, S.Offset + S.Bytes);
  uint64_t UniQW = (UniBytes + 15) / 16;
  uint64_t Spill = F.getFnAttributeAsParsedInteger("vu-spill-qw", 0);
  // The constant tables, under the spills: the EE writes them once, from
  // the header's CONST, before the program runs.
  uint64_t ConstQW = 0;
  for (GlobalVariable *GV : Consts)
    ConstQW += DL.getTypeAllocSize(GV->getValueType()) / 16;
  Attribute CPUAttr = F.getFnAttribute("target-cpu");
  bool OnVU0 = CPUAttr.isValid() && CPUAttr.getValueAsString() == "vu0";
  uint64_t MemQW = OnVU0 ? 256 : 1024;
  if (Spill + ConstQW >= MemQW)
    error("the constant tables (" + Twine(ConstQW) + " quadwords) and " +
          Twine(Spill) + " for spills do not fit data memory");
  uint64_t ConstAt = MemQW - Spill - ConstQW;

  // The item index and count, used by the code.
  SmallVector<IntrinsicInst *, 4> IndexCalls, CountCalls;
  for (Instruction &I : instructions(F))
    if (auto *II = dyn_cast<IntrinsicInst>(&I)) {
      if (II->getIntrinsicID() == Intrinsic::vu_item_index)
        IndexCalls.push_back(II);
      else if (II->getIntrinsicID() == Intrinsic::vu_item_count)
        CountCalls.push_back(II);
    }
  bool PerItem = !IndexCalls.empty();

  // The items are VU data memory itself, from quadword 0: the program has no
  // items in the sense of this pass, and does its own buffers.
  bool Memory = Items && Items->getMetadata("vu.memory");
  if (IsCallee && ((Items && !Memory) || PerItem || !CountCalls.empty()))
    error("a function that is called has no items: pass them as arguments");
  if (Memory && (!IndexCalls.empty() || !CountCalls.empty()))
    error("a program over VU memory has no items: no item index or count");
  uint64_t ItemQW = 0;
  if (Items) {
    Type *T = Items->getValueType();
    if (auto *AT = dyn_cast<ArrayType>(T))
      T = AT->getElementType();
    uint64_t Size = DL.getTypeAllocSize(T);
    if (Size % 16)
      error("an item is a whole number of quadwords");
    ItemQW = Size / 16;
    if (Memory && ItemQW != 1)
      error("VU memory is addressed in quadwords: its element is a float4 or "
            "an int4");
  }
  if (Failed)
    return true;

  if (!Memory && !IsCallee && Info.NumEntries > 1) {
    error("several programs in one module are compute programs over VU memory");
    return true;
  }

  // The new entry block in front of the code; allocas stay in it.
  BasicBlock *Body = &F.getEntryBlock();
  BasicBlock *Entry = BasicBlock::Create(Ctx, "vu.entry", &F, Body);
  for (Instruction &I : make_early_inc_range(*Body))
    if (auto *AI = dyn_cast<AllocaInst>(&I); AI && AI->isStaticAlloca())
      AI->moveBefore(*Entry, Entry->end());
  IRBuilder<> B(Entry);
  Type *I16 = B.getInt16Ty();

  // The private globals: an alloca each, set at the start of each item (or
  // of the program, for !vu.carry), and promoted to registers below.
  SmallVector<AllocaInst *, 4> Allocas;
  SmallVector<std::pair<AllocaInst *, GlobalVariable *>, 4> PerItemInit;
  for (GlobalVariable *GV : Privates) {
    AllocaInst *AI = B.CreateAlloca(GV->getValueType(), nullptr, GV->getName());
    Allocas.push_back(AI);
    // The alloca is in address space 0: the accesses are retargeted (the
    // other functions are inlined).
    retargetPointer(GV, AI, F);
    if (GV->getMetadata("vu.carry") || !PerItem) {
      if (GV->hasInitializer())
        B.CreateStore(GV->getInitializer(), AI);
    } else {
      PerItemInit.push_back({AI, GV});
    }
  }

  Value *Count = nullptr;
  if (!Memory && !IsCallee)
    Count = B.CreateIntrinsic(Intrinsic::vu_ilw, {},
                              {B.getInt16(0), B.getInt32(0)}, nullptr, "n");

  // The uniforms are after the item count (0 without one), or where a program
  // over VU memory places them.
  uint64_t UniAt = Memory || (IsCallee && hasMemory(M)) ? 0 : 1;
  Value *UniBase = placeUniforms(Entry);
  bool Placed = UniBase;
  if (Placed && !Memory)
    error("only a program over VU memory places its uniforms");
  if (Failed)
    return true;
  B.SetInsertPoint(Entry);
  if (!UniBase)
    UniBase = B.getInt16(UniAt);
  SmallVector<Instruction *, 16> InAccesses, OutAccesses;
  for (const Slot &S : Uniforms) {
    collectAccesses(S.GV, F, InAccesses);
    if (any_of(InAccesses, [](Instruction *I) { return isa<StoreInst>(I); })) {
      error("uniform " + S.GV->getName() + " is written");
      return true;
    }
    replaceGlobal(S.GV, qwPointer(B, S.GV, UniBase, S.Offset));
  }
  // The constant tables: read only, as the uniforms.
  uint64_t TableAt = ConstAt;
  for (GlobalVariable *GV : Consts) {
    collectAccesses(GV, F, InAccesses);
    replaceGlobal(GV, qwPointer(B, GV, B.getInt16(TableAt)));
    TableAt += DL.getTypeAllocSize(GV->getValueType()) / 16;
  }
  for (Instruction *I : InAccesses)
    I->setMetadata("vu.uniform.load", MDNode::get(Ctx, {}));
  uint64_t DataQW = UniAt + UniQW;
  if (ConstQW && !Memory && Items)
    error("a compute program with items has no constant tables (read at "
          "run-time indices); VU_MEMORY programs do");
  if (Items) {
    // A compute program reads and writes its items, and only reads the
    // uniforms (addAliasScopes).
    SmallVector<SmallVector<Instruction *, 16>, 4> ViewAccesses;
    for (GlobalVariable *GV : Views) {
      SmallVector<Instruction *, 16> Accesses;
      collectAccesses(GV, F, Accesses);
      OutAccesses.append(Accesses);
      if (Memory && getMDInt(GV->getMetadata("vu.memory"), 0).value_or(0))
        ViewAccesses.push_back(std::move(Accesses));
      replaceGlobal(GV, qwPointer(B, GV, B.getInt16(Memory ? 0 : DataQW)));
    }
    addViewScopes(ViewAccesses);
  }
  for (IntrinsicInst *II : CountCalls) {
    II->replaceAllUsesWith(Count);
    II->eraseFromParent();
  }

  PHINode *Index = nullptr;
  if (PerItem) {
    // vu.entry -> vu.item (phis) -> code ... -> vu.next -> vu.item / vu.done
    BasicBlock *Item = BasicBlock::Create(Ctx, "vu.item", &F, Body);
    BasicBlock *Next = BasicBlock::Create(Ctx, "vu.next", &F);
    BasicBlock *Done = BasicBlock::Create(Ctx, "vu.done", &F);
    Value *Empty = B.CreateICmpEQ(Count, B.getInt16(0), "empty");
    B.CreateCondBr(Empty, Done, Item);

    B.SetInsertPoint(Item);
    Index = B.CreatePHI(I16, 2, "i");
    Index->addIncoming(B.getInt16(0), Entry);
    for (auto [AI, GV] : PerItemInit)
      if (GV->hasInitializer())
        B.CreateStore(GV->getInitializer(), AI);
    B.CreateBr(Body);
    for (IntrinsicInst *II : IndexCalls) {
      II->replaceAllUsesWith(Index);
      II->eraseFromParent();
    }

    // The end of the code for one item goes to the next item.
    for (BasicBlock &BB : F)
      if (auto *RI = BB.empty() ? nullptr : dyn_cast<ReturnInst>(&BB.back())) {
        UncondBrInst::Create(Next, &BB);
        RI->eraseFromParent();
      }
    B.SetInsertPoint(Next);
    Value *INext = B.CreateAdd(Index, B.getInt16(1), "i.next");
    Index->addIncoming(INext, Next);
    B.CreateCondBr(B.CreateICmpEQ(INext, Count, "last"), Done, Item);

    B.SetInsertPoint(Done);
    B.CreateRetVoid();

    // A straight-line item is a loop of one block, which the pipeliner takes.
    MergeBlockIntoPredecessor(Body);
    if (BasicBlock *Pred = Next->getSinglePredecessor();
        Pred && Pred->getSingleSuccessor() == Next)
      MergeBlockIntoPredecessor(Next);
  } else {
    B.CreateBr(Body);
  }

  if (!OutAccesses.empty())
    addAliasScopes(InAccesses, OutAccesses);
  hoistToEntry(Entry);
  if (!Allocas.empty()) {
    DominatorTree DT(F);
    PromoteMemToReg(Allocas, DT);
    // The item counter first, then the values carried from item to item.
    if (Index)
      Index->moveBefore(Index->getParent()->begin());
  }

  if (IsCallee) {
    // A second copy for a caller with a constant argument would be smaller or
    // faster, but there is one, for all.
    F.addFnAttr(Attribute::NoDuplicate);
    return true;
  }

  // The layout for the EE.
  H << "/* compute program " << F.getName()
    << ": VU data memory layout, in quadwords */\n";
  for (const Slot &S : Uniforms) {
    H << "#define " << P << upper(S.GV->getName()) << " "
      << UniAt + S.Offset / 16;
    if (S.Offset % 16)
      H << "  /* field " << "xyzw"[S.Offset % 16 / 4] << " */";
    H << "\n";
  }
  if (Placed)
    H << "#define " << P << "UNI_QW " << UniQW
      << "  /* uniforms, from where the program places them */\n";
  H << "#define " << P << "ENTRY " << 2 * Number
    << "  /* micro address, 64-bit units */\n";
  if (Memory) {
    H << "#define " << P << "DATA_AT " << (Placed ? 0 : DataQW)
      << "  /* free data memory, after the uniforms */\n";
  } else {
    H << "#define " << P << "N 0  /* the item count, field x */\n";
    if (Items)
      H << "#define " << P << upper(Items->getName()) << " " << DataQW
        << "  /* the items */\n";
    H << "#define " << P << "SIZE " << DataQW
      << "  /* quadwords before the items */\n";
    H << "#define " << P << "ITEM_QW " << ItemQW
      << "  /* quadwords per item */\n";
    H << "#define " << P << "FORMAT 0x0C  /* UNPACK V4-32 */\n";
    H << "#define " << P << "DBUF 0  /* no double buffering */\n";
  }
  if (ConstQW) {
    std::string Lo = StringRef(P).lower() + "const";
    H << "#define " << P << "CONST_AT " << ConstAt
      << "  /* the constant tables (static const arrays read at run-time "
         "indices): CONST_QW quadwords from CONST, written before the "
         "program runs */\n";
    H << "#define " << P << "CONST_QW " << ConstQW << "\n";
    uint64_t At = ConstAt;
    for (GlobalVariable *GV : Consts) {
      H << "#define " << P << upper(sourceName(GV->getName())) << " " << At
        << "\n";
      At += DL.getTypeAllocSize(GV->getValueType()) / 16;
    }
    H << "static const unsigned int " << Lo << "[" << 4 * ConstQW
      << "] __attribute__((aligned(16), unused)) = {";
    unsigned K = 0;
    for (GlobalVariable *GV : Consts) {
      auto *A = cast<ConstantArray>(GV->getInitializer());
      for (Use &Q : A->operands())
        for (unsigned L = 0; L != 4; ++L) {
          auto *CI = cast<ConstantInt>(
              cast<Constant>(Q.get())->getAggregateElement(L));
          H << (K ? "," : "") << (K % 8 ? " " : "\n  ") << "0x"
            << utohexstr(CI->getZExtValue(), /*LowerCase=*/true) << "u";
          ++K;
        }
    }
    H << "};\n";
    H << "#define " << P << "CONST " << Lo << "\n";
  }
  if (Spill)
    H << "#define " << P << "SPILL_QW " << Spill
      << "  /* at the top of data memory */\n";
  H << "\n";

  F.removeFnAttr("vu-entry");
  for (Slot &S : Uniforms)
    S.GV->removeDeadConstantUsers();
  return true;
}

/// The quadword that a program over VU memory gives for its uniforms
/// (llvm.vu.uniforms.at, once, at the start of the program), computed in
/// \p Entry; null without one.
Value *EntryLowering::placeUniforms(BasicBlock *Entry) {
  IntrinsicInst *At = nullptr;
  for (Instruction &I : instructions(F))
    if (auto *II = dyn_cast<IntrinsicInst>(&I);
        II && II->getIntrinsicID() == Intrinsic::vu_uniforms_at) {
      if (At) {
        error("the uniforms are placed once");
        return nullptr;
      }
      At = II;
    }
  if (!At)
    return nullptr;
  BasicBlock *Body = Entry->getNextNode();
  std::function<bool(Value *)> Move = [&](Value *V) -> bool {
    auto *I = dyn_cast<Instruction>(V);
    if (!I)
      return isa<Constant>(V);
    if (I->getParent() == Entry)
      return true;
    auto *II = dyn_cast<IntrinsicInst>(I);
    bool Simple = isa<BinaryOperator, CastInst>(I) ||
                  (II && II->getIntrinsicID() == Intrinsic::vu_xitop);
    if (I->getParent() != Body || !Simple || !all_of(I->operands(), [&](Use &U) {
          return isa<Function>(U) || Move(U);
        }))
      return false;
    I->moveBefore(*Entry, Entry->end());
    return true;
  };
  Value *QW = At->getArgOperand(0);
  if (At->getParent() != Body || !Move(QW)) {
    error("the place of the uniforms is given at the start of the program, "
          "from ITOP and constants");
    return nullptr;
  }
  At->eraseFromParent();
  return QW;
}

/// The registers that a value of type \p T takes as an argument or a result of
/// a call: a VF for each float and each vector of up to four fields, a VI for
/// each integer. Returns false for what does not go in registers.
static bool getRegTypes(Type *T, SmallVectorImpl<Type *> &Regs) {
  LLVMContext &Ctx = T->getContext();
  if (T->isVoidTy())
    return true;
  if (auto *ST = dyn_cast<StructType>(T))
    return all_of(ST->elements(),
                  [&](Type *E) { return getRegTypes(E, Regs); });
  if (auto *AT = dyn_cast<ArrayType>(T)) {
    for (uint64_t K = 0; K != AT->getNumElements(); ++K)
      if (!getRegTypes(AT->getElementType(), Regs))
        return false;
    return true;
  }
  if (auto *VT = dyn_cast<FixedVectorType>(T)) {
    Type *E = VT->getElementType();
    if (!E->isFloatTy() && !E->isIntegerTy(32))
      return false;
    Regs.append(divideCeil(VT->getNumElements(), 4),
                FixedVectorType::get(E, 4));
    return true;
  }
  if (T->isIntegerTy() && T->getIntegerBitWidth() <= 32) {
    Regs.push_back(Type::getInt16Ty(Ctx));
    return true;
  }
  Regs.push_back(T);
  return T->isFloatTy();
}

/// The registers of \p V, as getRegTypes has them. Integers are 16 bits on the
/// VU (VUNarrowInt).
static void toRegs(IRBuilder<> &B, Value *V, SmallVectorImpl<Value *> &Regs) {
  Type *T = V->getType();
  if (isa<StructType, ArrayType>(T)) {
    unsigned N = isa<StructType>(T) ? T->getStructNumElements()
                                    : T->getArrayNumElements();
    for (unsigned K = 0; K != N; ++K)
      toRegs(B, B.CreateExtractValue(V, K), Regs);
  } else if (auto *VT = dyn_cast<FixedVectorType>(T)) {
    unsigned N = VT->getNumElements();
    for (unsigned K = 0; K < N; K += 4) {
      SmallVector<int, 4> Mask;
      for (unsigned L = K; L != K + 4; ++L)
        Mask.push_back(L < N ? int(L) : PoisonMaskElem);
      Regs.push_back(N == 4 ? V : B.CreateShuffleVector(V, Mask));
    }
  } else if (T->isIntegerTy()) {
    Regs.push_back(B.CreateZExtOrTrunc(V, B.getInt16Ty()));
  } else {
    Regs.push_back(V);
  }
}

/// The value of type \p T in \p Regs, whose first ones it takes.
static Value *fromRegs(IRBuilder<> &B, Type *T, ArrayRef<Value *> &Regs) {
  auto Take = [&] {
    Value *V = Regs.front();
    Regs = Regs.drop_front();
    return V;
  };
  if (isa<StructType, ArrayType>(T)) {
    unsigned N = isa<StructType>(T) ? T->getStructNumElements()
                                    : T->getArrayNumElements();
    Value *V = PoisonValue::get(T);
    for (unsigned K = 0; K != N; ++K)
      V = B.CreateInsertValue(
          V, fromRegs(B, ExtractValueInst::getIndexedType(T, K), Regs), K);
    return V;
  }
  if (auto *VT = dyn_cast<FixedVectorType>(T)) {
    unsigned N = VT->getNumElements();
    if (N == 4)
      return Take();
    if (N < 4) {
      auto Mask = to_vector<4>(seq<int>(0, N));
      return B.CreateShuffleVector(Take(), Mask);
    }
    Value *V = PoisonValue::get(T), *R = nullptr;
    for (unsigned K = 0; K != N; ++K) {
      if (K % 4 == 0)
        R = Take();
      V = B.CreateInsertElement(V, B.CreateExtractElement(R, K % 4), K);
    }
    return V;
  }
  return T->isIntegerTy() ? B.CreateSExtOrTrunc(Take(), T) : Take();
}

/// Calls \p Fn (pointer, type) for each float, integer and vector of a \p T at
/// \p P. The places are those of \p DL: the code has them as byte offsets.
static void forEachField(IRBuilder<> &B, Value *P, Type *T,
                         const DataLayout &DL,
                         function_ref<void(Value *, Type *)> Fn) {
  auto At = [&](uint64_t Offset) {
    return Offset ? B.CreateConstInBoundsGEP1_32(B.getInt8Ty(), P, Offset) : P;
  };
  if (auto *ST = dyn_cast<StructType>(T)) {
    for (unsigned K = 0; K != ST->getNumElements(); ++K)
      forEachField(B, At(DL.getStructLayout(ST)->getElementOffset(K)),
                   ST->getElementType(K), DL, Fn);
  } else if (auto *AT = dyn_cast<ArrayType>(T)) {
    for (uint64_t K = 0; K != AT->getNumElements(); ++K)
      forEachField(B, At(K * DL.getTypeAllocSize(AT->getElementType())),
                   AT->getElementType(), DL, Fn);
  } else {
    Fn(P, T);
  }
}

/// The registers of a \p T in memory, as toRegs.
static void loadRegs(IRBuilder<> &B, Value *P, Type *T, const DataLayout &DL,
                     SmallVectorImpl<Value *> &Regs) {
  forEachField(B, P, T, DL, [&](Value *At, Type *E) {
    toRegs(B, B.CreateAlignedLoad(E, At, Align(4)), Regs);
  });
}

static void storeRegs(IRBuilder<> &B, Value *P, Type *T, const DataLayout &DL,
                      ArrayRef<Value *> &Regs) {
  forEachField(B, P, T, DL, [&](Value *At, Type *E) {
    B.CreateAlignedStore(fromRegs(B, E, Regs), At, Align(4));
  });
}

/// The function with the code of the noinline function \p Old whose arguments
/// and results are in registers: a pointer, for a struct or an inout or out
/// parameter of HLSL, becomes the value that is behind it, and what the
/// function writes there a result. The calls of \p Old call it instead.
/// Returns null after an error.
static Function *getCallee(Function &Old) {
  Module &M = *Old.getParent();
  LLVMContext &Ctx = M.getContext();
  // The layout of structs in clang's code (VUHLSLAdapter).
  Attribute Layout = Old.getFnAttribute(VU::StructLayoutAttr);
  DataLayout DL =
      Layout.isValid() ? DataLayout(Layout.getValueAsString()) : M.getDataLayout();
  auto Error = [&](const Twine &Msg) -> Function * {
    Ctx.diagnose(DiagnosticInfoUnsupported(Old, "VU: " + Msg));
    return nullptr;
  };
  SmallVector<CallInst *, 4> Calls;
  for (User *U : Old.users()) {
    auto *CI = dyn_cast<CallInst>(U);
    if (!CI || CI->getCalledFunction() != &Old)
      return Error("a function is only called, by its name");
    if (CI->getFunction() == &Old)
      return Error("a function cannot call itself");
    Calls.push_back(CI);
  }

  // The type behind each pointer, and whether it goes in and comes out.
  struct Param {
    Type *T;
    bool Pointer = false, In = true, Out = false;
  };
  SmallVector<Param, 8> Params;
  SmallVector<Type *, 8> InRegs, OutRegs;
  bool Fits = getRegTypes(Old.getReturnType(), OutRegs);
  for (Argument &A : Old.args()) {
    Param P{A.getType()};
    if (auto *PT = dyn_cast<PointerType>(A.getType())) {
      P.Pointer = true;
      P.T = A.getParamByValType();
      if (Type *S = A.getParamStructRetType()) {
        P.T = S;
        P.In = false;
      }
      P.Out = !A.hasByValAttr() && !A.onlyReadsMemory();
      for (CallInst *CI : Calls)
        if (auto *AI = dyn_cast<AllocaInst>(CI->getArgOperand(A.getArgNo()));
            !P.T && AI)
          P.T = AI->getAllocatedType();
      if (!P.T || PT->getAddressSpace() != 0)
        return Error("argument " + Twine(A.getArgNo() + 1) +
                     " of a function that is called is not a value");
    }
    Fits &= (!P.In || getRegTypes(P.T, InRegs)) &&
            (!P.Out || getRegTypes(P.T, OutRegs));
    Params.push_back(P);
  }
  if (!Fits)
    return Error("the arguments and results of a function that is called are "
                 "floats, integers, vectors and structs of them");

  Type *RetTy = OutRegs.empty()       ? Type::getVoidTy(Ctx)
                : OutRegs.size() == 1 ? OutRegs[0]
                                      : StructType::get(Ctx, OutRegs);
  Function *New =
      Function::Create(FunctionType::get(RetTy, InRegs, /*isVarArg=*/false),
                       GlobalValue::InternalLinkage, "", M);
  New->takeName(&Old);
  New->copyAttributesFrom(&Old);
  New->setAttributes(AttributeList::get(Ctx, AttributeList::FunctionIndex,
                                        AttrBuilder(Ctx, Old.getAttributes()
                                                             .getFnAttrs())));
  New->removeFnAttr(Attribute::Memory); // what of it is about the pointers
  New->removeFnAttr(Attribute::AlwaysInline);
  New->setVisibility(GlobalValue::DefaultVisibility);
  New->setComdat(nullptr);
  New->setCallingConv(CallingConv::C);
  New->addFnAttr(Attribute::NoInline);
  New->addFnAttr(VU::CalleeAttr);
  New->removeFnAttr(VU::StructLayoutAttr);

  // The new function is a call of the old one, inlined.
  IRBuilder<> B(BasicBlock::Create(Ctx, "entry", New));
  SmallVector<Value *, 8> Args, Results;
  for (const Param &P : Params)
    Args.push_back(P.Pointer ? B.CreateAlloca(P.T) : nullptr);
  SmallVector<Value *, 8> Regs;
  for (Argument &A : New->args())
    Regs.push_back(&A);
  ArrayRef<Value *> Left(Regs);
  for (auto [P, A] : zip_equal(Params, Args)) {
    if (!P.Pointer)
      A = fromRegs(B, P.T, Left);
    else if (P.In)
      storeRegs(B, A, P.T, DL, Left);
  }
  CallInst *Body = B.CreateCall(&Old, Args);
  Body->setCallingConv(Old.getCallingConv());
  if (!Old.getReturnType()->isVoidTy())
    toRegs(B, Body, Results);
  for (auto [P, A] : zip_equal(Params, Args))
    if (P.Out)
      loadRegs(B, A, P.T, DL, Results);
  if (Results.empty())
    B.CreateRetVoid();
  else if (Results.size() == 1)
    B.CreateRet(Results[0]);
  else
    B.CreateAggregateRet(Results);
  InlineFunctionInfo IFI;
  if (InlineResult R = InlineFunction(*Body, IFI); !R.isSuccess())
    return Error(Twine("a function that is called: ") + R.getFailureReason());

  for (CallInst *CI : Calls) {
    B.SetInsertPoint(CI);
    Regs.clear();
    for (auto [P, A] : zip_equal(Params, CI->args()))
      if (P.Pointer && P.In)
        loadRegs(B, A, P.T, DL, Regs);
      else if (P.In)
        toRegs(B, A, Regs);
    CallInst *C = B.CreateCall(New, Regs);
    Results.clear();
    if (OutRegs.size() == 1)
      Results.push_back(C);
    else
      for (unsigned K = 0; K != OutRegs.size(); ++K)
        Results.push_back(B.CreateExtractValue(C, K));
    Left = Results;
    if (!CI->getType()->isVoidTy())
      CI->replaceAllUsesWith(fromRegs(B, CI->getType(), Left));
    for (auto [P, A] : zip_equal(Params, CI->args()))
      if (P.Out)
        storeRegs(B, A, P.T, DL, Left);
    CI->eraseFromParent();
  }
  Old.eraseFromParent();
  return New;
}

/// Inlines the calls in \p F, and adds the noinline functions that are left,
/// as getCallee makes them, to \p Callees, with what they call. Returns false
/// after an error. \p Path is the functions around: none may call itself, the
/// VU has no stack.
static bool collectCallees(Function &F, SmallVectorImpl<Function *> &Callees,
                           SmallVectorImpl<Function *> &Path) {
  inlineCalls(F);
  Path.push_back(&F);
  for (bool Again = true; Again;) {
    Again = false;
    for (Instruction &I : instructions(F)) {
      auto *CB = dyn_cast<CallBase>(&I);
      Function *Callee = CB ? CB->getCalledFunction() : nullptr;
      if (!Callee || Callee->isDeclaration())
        continue;
      if (is_contained(Path, Callee)) {
        F.getContext().diagnose(DiagnosticInfoUnsupported(
            *Callee, "VU: a function cannot call itself"));
        return false;
      }
      if (is_contained(Callees, Callee))
        continue;
      Function *New = getCallee(*Callee);
      if (!New)
        return false;
      if (!collectCallees(*New, Callees, Path))
        return false;
      Callees.push_back(New);
      // The calls in F are other instructions now.
      Again = true;
      break;
    }
  }
  Path.pop_back();
  return true;
}

static bool collectCallees(Function &F, SmallVectorImpl<Function *> &Callees) {
  SmallVector<Function *, 4> Path;
  return collectCallees(F, Callees, Path);
}

static bool lowerEntries(Module &M) {
  std::string Header;
  // One program, or several over VU data memory.
  SmallVector<Function *, 2> Entries;
  for (Function &F : M) {
    Attribute A = F.getFnAttribute("vu-entry");
    if (!A.isValid() || F.isDeclaration())
      continue;
    if (A.getValueAsString() == "compute")
      Entries.push_back(&F);
    else
      M.getContext().diagnose(
          DiagnosticInfoUnsupported(F, "VU: \"vu-entry\" is \"compute\""));
  }
  if (Entries.empty())
    return false;
  bool Failed = false;
  // The functions that stay, each before the calls in it are looked at.
  SmallVector<Function *, 2> Callees;
  for (Function *F : Entries)
    Failed |= !collectCallees(*F, Callees);
  if (Failed) {
    // The calls that are left do not compile either.
    for (Function *F : Entries) {
      F->deleteBody();
      F->removeFnAttr("vu-entry");
    }
    return true;
  }
  ProgramInfo Info;
  Info.NumEntries = Entries.size();
  Info.HasCallees = !Callees.empty();
  for (Function *F : Entries)
    for (Instruction &I : instructions(F))
      if (auto *II = dyn_cast<IntrinsicInst>(&I))
        Info.UniformsPlaced |= II->getIntrinsicID() == Intrinsic::vu_uniforms_at;
  SmallVector<Function *, 4> All(ArrayRef<Function *>{Entries});
  All.append(Callees);
  for (auto [K, F] : enumerate(All)) {
    EntryLowering L(M, *F, K, Info);
    L.run(Header);
    Failed |= L.failed();
  }
  // A program with errors is not compiled: what is left of it has accesses
  // that the later passes do not take.
  if (Failed)
    for (Function *F : All) {
      F->deleteBody();
      F->removeFnAttr("vu-entry");
    }
  // The code starts with a jump to each entry: entry k is at address 2 k. The
  // entries are local symbols, so that the assembler resolves the jumps. With
  // functions a single entry has one too: it is not the first code.
  if ((Entries.size() > 1 || !Callees.empty()) && !Failed) {
    for (Function *F : Entries) {
      F->setLinkage(GlobalValue::InternalLinkage);
      F->setVisibility(GlobalValue::DefaultVisibility);
      appendToUsed(M, {F});
    }
    std::string Table = "\t.section .vutext,\"ax\",@progbits\n";
    for (Function *F : Entries)
      Table += ("\tnop\tb " + F->getName() + "\n\tnop\tnop\n").str();
    M.appendModuleInlineAsm(Table);
  }
  // The globals are gone, and so are the functions that were inlined.
  for (GlobalVariable &GV : make_early_inc_range(M.globals())) {
    GV.removeDeadConstantUsers();
    if (GV.use_empty() && GV.getAddressSpace() >= VUAS::Uniform &&
        GV.getAddressSpace() <= VUAS::Const)
      GV.eraseFromParent();
  }
  for (Function &F : make_early_inc_range(M))
    if (!F.isDeclaration() && F.use_empty() && F.hasLocalLinkage())
      F.eraseFromParent();
  // The header goes into a section of its own, for llvm-objcopy
  // --dump-section .vu.header=<file>.
  if (!Header.empty()) {
    Constant *Str = ConstantDataArray::getString(M.getContext(), Header,
                                                 /*AddNull=*/false);
    auto *GV =
        new GlobalVariable(M, Str->getType(), /*isConstant=*/true,
                           GlobalValue::PrivateLinkage, Str, "vu.header");
    GV->setSection(".vu.header");
    GV->setAlignment(llvm::Align(1));
    appendToUsed(M, {GV});
  }
  return true;
}

namespace {
class VUEntryLoweringLegacy : public ModulePass {
public:
  static char ID;
  VUEntryLoweringLegacy() : ModulePass(ID) {}
  StringRef getPassName() const override { return "VU entry lowering"; }
  bool runOnModule(Module &M) override { return lowerEntries(M); }
};
} // namespace

char VUEntryLoweringLegacy::ID = 0;

INITIALIZE_PASS(VUEntryLoweringLegacy, DEBUG_TYPE, "VU entry lowering", false,
                false)

ModulePass *llvm::createVUEntryLoweringPass() {
  return new VUEntryLoweringLegacy();
}

PreservedAnalyses VUEntryLoweringPass::run(Module &M, ModuleAnalysisManager &) {
  return lowerEntries(M) ? PreservedAnalyses::none() : PreservedAnalyses::all();
}
