//===-- VUHLSLAdapter.cpp - HLSL from clang's SPIR-V output to VU ---------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// HLSL for the VUs is compiled by clang for SPIR-V
// (-triple spirv-unknown-vulkan1.3-vertex or -compute) and then by `opt
// -mtriple=vu`. clang's output has the shape of a VU entry function already;
// this pass turns it into one (VUEntryABI.md) and gives the module the VU
// data layout:
//
//  * the entry ("hlsl.shader") becomes "vu-entry", vertex or compute;
//  * cbuffer members (address space 12, !hlsl.cbs) become uniforms at the
//    offsets of clang's cbuffer layout, the cbuffers one after the other;
//  * inputs (7) become vertex inputs in the order of their locations, their
//    UNPACK format from a suffix of the semantic (COLOR_V4_8U) or else from
//    the type (float3: V3_32), and for an integer input with more fields than
//    the format the value of the others (TEXCOORD_V2_16_F4096: int3 (s, t,
//    4096)); SV_VertexID is the vertex index;
//  * outputs (8) with a GIF_<register> semantic (GIF_XYZ2, or GIF_XYZF2_A
//    and GIF_XYZF2_B for two of one register) become the GIF registers, in
//    the order of their locations;
//  * or the outputs are the standard ones, SV_Position (clip space), COLOR0
//    and TEXCOORD0: the adapter adds what a GPU does after a vertex shader, the
//    division by w, the viewport (two uniforms after the program's) and the
//    GIF formats, as ST, RGBAQ and XYZ2;
//  * the one structured buffer of a compute program becomes its items,
//    GetDimensions the item count and SV_DispatchThreadID the item index; in
//    register space 1 (vu.hlsli's VU_MEMORY) it is VU data memory itself,
//    from quadword 0, and the program has no items;
//  * static variables (10) that are written keep their value from item to
//    item (as in C), others are constants: a constant array read at run-time
//    indices becomes a table in VU data memory (address space 6), one
//    quadword per element, which the EE writes (VUEntryLowering's CONST);
//  * the llvm.spv.* intrinsics become generic IR, llvm.matrix.multiply sums
//    of products, and the convergence tokens go away;
//  * calls to the functions that vu.hlsli declares without a body,
//    vu::__<name>, become the VU intrinsics llvm.vu.<name> (clip, fcand,
//    fcor, fcget; in a compute program xtop, xitop, xgkick and yield).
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
#include "llvm/Support/Regex.h"
#include "llvm/TargetParser/Triple.h"
#include "llvm/Transforms/Utils/Cloning.h"
#include "llvm/Transforms/Utils/Local.h"
#include <map>

using namespace llvm;

#define DEBUG_TYPE "vu-hlsl-adapter"

static cl::opt<unsigned>
    BufferQW("vu-buffer-qw",
             cl::desc("VU1 buffer size of HLSL vertex programs, quadwords"),
             cl::init(0));
static cl::opt<unsigned>
    SpillQW("vu-spill-qw",
            cl::desc("quadwords at the top of VU data memory for spills"),
            cl::init(0));
static cl::opt<unsigned>
    Indexed("vu-indexed",
            cl::desc("indexed HLSL vertex programs: vertices per batch"),
            cl::init(0));
static cl::opt<unsigned>
    Contexts("vu-contexts",
             cl::desc("contexts of HLSL vertex programs: 1 or 2 (default)"),
             cl::init(0));
static cl::opt<std::string>
    HeaderPrefix("vu-header-prefix",
                 cl::desc("prefix of the layout header's macros"),
                 cl::init("VU_"));
static cl::opt<std::string>
    CPU("vu-cpu", cl::desc("vu0 or vu1 for a compute program"), cl::init(""));

namespace {
/// SPIR-V address spaces of clang's HLSL output.
enum : unsigned {
  SPVInput = 7,
  SPVOutput = 8,
  SPVPrivate = 10,
  SPVDevice = 11,
  SPVConstant = 12,
};

/// SPIR-V decorations and built-ins in !spirv.Decorations.
enum : unsigned {
  DecBuiltIn = 11,
  DecLocation = 30,
  BuiltInPosition = 0,
  BuiltInVertexIndex = 42,
};

class Adapter {
  Module &M;
  LLVMContext &Ctx;
  Function *Entry = nullptr; // the first of Entries
  /// The programs of the module: one, or several compute programs over VU
  /// data memory (VU_MEMORY).
  SmallVector<Function *, 2> Entries;
  bool Vertex = false;
  bool Failed = false;
  /// Bytes of the cbuffers' uniforms.
  uint64_t UniformEnd = 0;
  /// The outputs of a program with SV_Position, for lowerStandardOutputs.
  GlobalVariable *Position = nullptr;
  SmallVector<GlobalVariable *, 4> StandardOutputs;
  /// vu.hlsli's clipper (VU_CLIP), of a program with standard outputs: the
  /// program gets a variant that clips. The position before the division by w
  /// and the store of XYZ2, for that variant.
  Function *Clipper = nullptr;
  Value *ClipP = nullptr;
  StoreInst *ClipXYZ = nullptr;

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
  void lowerInputsOutputs();
  void lowerStandardOutputs();
  void addClipVariant();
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

/// Location or built-in of a global, from !spirv.Decorations.
static std::optional<unsigned> getDecoration(GlobalVariable *GV, unsigned D) {
  MDNode *MD = GV->getMetadata("spirv.Decorations");
  if (!MD)
    return std::nullopt;
  for (const MDOperand &Op : MD->operands()) {
    auto *N = dyn_cast<MDNode>(Op);
    if (!N || N->getNumOperands() < 2)
      continue;
    auto *K = mdconst::dyn_extract<ConstantInt>(N->getOperand(0));
    auto *V = mdconst::dyn_extract<ConstantInt>(N->getOperand(1));
    if (K && V && K->getZExtValue() == D)
      return V->getZExtValue();
  }
  return std::nullopt;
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
  UniformEnd = Base;
  CBs->eraseFromParent();
}

/// The format suffix of a semantic: _V4_8U, and for an integer input with more
/// fields than the format, the value of the others (_V2_16_F4096).
static constexpr const char *FormatSuffix =
    "_(S|V2|V3|V4)_(32|16|8|5)(U?)(_F([0-9]+))?$";

/// The UNPACK format of an input: a suffix of the semantic (_V4_8U, then
/// _f<n> for _F<n>), or the 32-bit format of its type.
static std::string getFormat(StringRef Semantic, Type *T) {
  Regex Suffix(FormatSuffix, Regex::IgnoreCase);
  SmallVector<StringRef, 6> Matches;
  if (Suffix.match(Semantic, &Matches)) {
    std::string F = Matches[1].lower();
    F += F == "s" ? Matches[2].str() : "_" + Matches[2].str();
    F += Matches[3].lower();
    if (!Matches[5].empty())
      F += "_f" + Matches[5].str();
    return F;
  }
  unsigned N = 1;
  if (auto *VT = dyn_cast<FixedVectorType>(T))
    N = VT->getNumElements();
  return N == 1 ? "s32" : "v" + utostr(N) + "_32";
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

static bool hasFormatSuffix(StringRef Name) {
  return Regex(FormatSuffix, Regex::IgnoreCase).match(Name);
}

static bool isGifRegister(StringRef Name) {
  return is_contained(
      {"rgbaq", "st", "uv", "xyzf2", "xyz2", "fog", "xyzf3", "xyz3"},
      Name.lower());
}

void Adapter::lowerInputsOutputs() {
  // With SV_Position the outputs are the standard ones.
  for (GlobalVariable &GV : M.globals())
    if (Vertex && GV.getAddressSpace() == SPVOutput &&
        getDecoration(&GV, DecBuiltIn) == BuiltInPosition)
      Position = &GV;
  for (GlobalVariable &GV : make_early_inc_range(M.globals())) {
    unsigned AS = GV.getAddressSpace();
    if (AS != SPVInput && AS != SPVOutput)
      continue;
    std::string Name = GV.getName().str();
    if (Position && AS == SPVOutput) {
      if (&GV != Position)
        StandardOutputs.push_back(&GV);
      continue;
    }
    if (std::optional<unsigned> B = getDecoration(&GV, DecBuiltIn)) {
      if (AS == SPVInput && *B == BuiltInVertexIndex) {
        // SV_VertexID: the index of the vertex in the batch.
        for (User *U : make_early_inc_range(GV.users()))
          if (auto *LI = dyn_cast<LoadInst>(U)) {
            IRBuilder<> B(LI);
            Value *I =
                B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_item_index, {});
            LI->replaceAllUsesWith(B.CreateZExtOrTrunc(I, LI->getType()));
            LI->eraseFromParent();
          }
        if (GV.use_empty())
          GV.eraseFromParent();
        continue;
      }
      error("unsupported system value " + Name);
      continue;
    }
    std::optional<unsigned> Loc = getDecoration(&GV, DecLocation);
    if (!Loc) {
      error("input or output " + Name + " without a location");
      continue;
    }
    // clang names the global by the semantic and its index (the trailing
    // digits of the semantic are its index: GIF_XYZ2 is GIF_XYZ, 2), and adds
    // a suffix for a name used twice. The name is tried with and without the
    // digits.
    StringRef Full = StringRef(Name).split('.').first;
    StringRef Semantic = Full.rtrim("0123456789");
    auto *New = new GlobalVariable(M, GV.getValueType(), /*isConstant=*/false,
                                   GlobalValue::ExternalLinkage, nullptr, "",
                                   nullptr, GlobalValue::NotThreadLocal,
                                   AS == SPVInput ? VUAS::Input : VUAS::Output);
    std::string Kind;
    if (AS == SPVInput) {
      Kind = getFormat(Full, GV.getValueType());
      if (Kind.find('_') == std::string::npos || !hasFormatSuffix(Full))
        Kind = getFormat(Semantic, GV.getValueType());
      else
        Semantic = Full;
    } else {
      if (!Full.starts_with_insensitive("GIF_")) {
        error("output " + Full +
              ": a VU vertex program writes SV_Position (with COLOR0 and "
              "TEXCOORD0) or GIF registers (GIF_RGBAQ, GIF_ST, GIF_XYZ2, "
              "...)");
        continue;
      }
      // GIF_<register>, and anything after another underscore to tell two
      // outputs to one register apart (GIF_XYZF2_A, GIF_XYZF2_B).
      StringRef Reg = Full.drop_front(4).split('_').first;
      Kind = isGifRegister(Reg) ? Reg.lower() : Reg.rtrim("0123456789").lower();
      if (!isGifRegister(Kind)) {
        error("output " + Full + ": unknown GIF register");
        continue;
      }
    }
    New->setMetadata(AS == SPVInput ? "vu.input" : "vu.output",
                     MDNode::get(Ctx, {ConstantAsMetadata::get(ConstantInt::get(
                                           Type::getInt32Ty(Ctx), *Loc)),
                                       MDString::get(Ctx, Kind)}));
    replaceGlobalBy(&GV, New);
    // The header names the inputs by their semantic, without the format.
    StringRef Base = AS == SPVInput ? Semantic : Full;
    if (hasFormatSuffix(Base)) {
      if (Regex("_F[0-9]+$", Regex::IgnoreCase).match(Base))
        Base = Base.substr(0, Base.rfind('_'));
      Base = Base.substr(0, Base.rfind('_', Base.rfind('_') - 1));
    }
    New->setName(Base.lower());
    // UNPACK makes 32-bit integers of 8- and 16-bit fields: an unsigned one
    // is never negative, and converts like a signed one (ITOF0).
    if (AS == SPVInput && !StringRef(Kind).split("_f").first.contains("32"))
      makeSignedConversions(New);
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

/// The outputs of a program with SV_Position as GIF registers, with what a
/// GPU does between a vertex shader and the rasterizer, but clipping: the
/// triangles must lie inside the guard band and in front of the eye.
void Adapter::lowerStandardOutputs() {
  if (!Position)
    return;
  static constexpr const char *Outputs =
      "a program with SV_Position writes COLOR0 and TEXCOORD0 beside it";
  GlobalVariable *Color = nullptr, *Tex = nullptr;
  for (GlobalVariable *GV : StandardOutputs) {
    StringRef Name = GV->getName().split('.').first;
    GlobalVariable **Slot = Name.equals_insensitive("COLOR0")      ? &Color
                            : Name.equals_insensitive("TEXCOORD0") ? &Tex
                                                                   : nullptr;
    if (!Slot || *Slot || !GV->getValueType()->getScalarType()->isFloatTy()) {
      error("output " + Name + ": " + Outputs + ", floats");
      return;
    }
    *Slot = GV;
  }

  // Each output is stored once, all in one block (clang stores the struct
  // that the shader returns).
  StoreInst *Last = nullptr;
  auto Take = [&](GlobalVariable *GV) -> Value * {
    GV->removeDeadConstantUsers();
    auto *SI = GV->hasOneUse() ? dyn_cast<StoreInst>(GV->user_back()) : nullptr;
    if (!SI || SI->getPointerOperand() != GV ||
        SI->getValueOperand()->getType() != GV->getValueType() ||
        SI->getFunction() != Entry ||
        (Last && Last->getParent() != SI->getParent())) {
      error("output " + GV->getName().split('.').first +
            ": not written once, at the end of the program");
      return nullptr;
    }
    if (!Last || Last->comesBefore(SI))
      Last = SI;
    return SI->getValueOperand();
  };
  Value *P = Take(Position);
  Value *C = Color ? Take(Color) : nullptr;
  Value *T = Tex ? Take(Tex) : nullptr;
  if (Failed)
    return;

  auto *F4 = FixedVectorType::get(Type::getFloatTy(Ctx), 4);
  auto *I4 = FixedVectorType::get(Type::getInt32Ty(Ctx), 4);
  GlobalVariable *Scale = addUniform("viewport_scale", F4, UniformEnd);
  GlobalVariable *Move = addUniform("viewport_move", F4, UniformEnd + 16);

  IRBuilder<> B(Last);
  FastMathFlags FMF;
  FMF.setAllowReassoc();
  FMF.setNoNaNs();
  FMF.setNoInfs();
  FMF.setNoSignedZeros();
  FMF.setAllowReciprocal();
  FMF.setApproxFunc();
  B.setFastMathFlags(FMF);

  unsigned Order = 0;
  auto Output = [&](Value *V, StringRef Reg) -> StoreInst * {
    auto *New = new GlobalVariable(M, V->getType(), /*isConstant=*/false,
                                   GlobalValue::ExternalLinkage, nullptr,
                                   "gif_" + Reg, nullptr,
                                   GlobalValue::NotThreadLocal, VUAS::Output);
    New->setMetadata("vu.output",
                     MDNode::get(Ctx, {ConstantAsMetadata::get(ConstantInt::get(
                                           Type::getInt32Ty(Ctx), Order++)),
                                       MDString::get(Ctx, Reg)}));
    return B.CreateStore(V, New);
  };

  P = Viewport{B, B.CreateLoad(F4, Scale), B.CreateLoad(F4, Move)}.apply(P);
  Value *Q = B.CreateFDiv(ConstantFP::get(B.getFloatTy(), 1.0),
                          B.CreateExtractElement(P, 3));
  if (T) {
    // s * q, t * q, q: the GS divides by q again for every pixel.
    auto *VT = dyn_cast<FixedVectorType>(T->getType());
    if (!VT)
      T = B.CreateInsertElement(PoisonValue::get(F4), T, uint64_t(0));
    else if (VT->getNumElements() == 1)
      T = B.CreateShuffleVector(T, {0, -1, -1, -1});
    else
      T = B.CreateShuffleVector(T, {0, 1, -1, -1});
    if (!VT || VT->getNumElements() == 1)
      T = B.CreateInsertElement(T, ConstantFP::get(B.getFloatTy(), 0.0), 1);
    T = B.CreateFMul(T, B.CreateVectorSplat(4, Q));
    Output(B.CreateInsertElement(T, Q, 2), "st");
  }
  if (C || T) {
    // 1.0 is 128 in the GS where a texture is multiplied by the colour, and
    // for alpha; without a texture the colour goes to the frame buffer, 255.
    // The GS takes Q for the texture at RGBAQ, so a texture needs one. The VU
    // rounds towards 0: the factors are a little larger, so that n / 255
    // times 255 is n, not n - 1.
    constexpr double Up = 1.0 + 1.0 / (1 << 19);
    Constant *One = ConstantFP::get(B.getFloatTy(), 1.0);
    Constant *RGB = ConstantFP::get(B.getFloatTy(), (T ? 128.0 : 255.0) * Up);
    Constant *Alpha = ConstantFP::get(B.getFloatTy(), 128.0 * Up);
    unsigned N = 0;
    if (C)
      if (auto *VT = dyn_cast<FixedVectorType>(C->getType()))
        N = VT->getNumElements();
    if (C && N < 3) {
      error("output COLOR0: a float3 or a float4");
      return;
    }
    if (!C)
      C = ConstantVector::getSplat(ElementCount::getFixed(4), One);
    else if (N == 3)
      C = B.CreateInsertElement(B.CreateShuffleVector(C, {0, 1, 2, -1}), One,
                                3);
    C = B.CreateFMul(C, ConstantVector::get({RGB, RGB, RGB, Alpha}));
    C = B.CreateMaxNum(C, ConstantFP::get(F4, 0.0));
    C = B.CreateMinNum(C, ConstantFP::get(F4, 255.0));
    // vu.hlsli's rgba8: the integer in the low bits of the mantissa.
    C = B.CreateFAdd(C, ConstantFP::get(F4, 12582912.0));
    Output(B.CreateBitCast(C, I4), "rgbaq");
  }
  ClipP = P;
  P = B.CreateFMul(P, B.CreateVectorSplat(4, Q));
  P = B.CreateFMul(P, ConstantFP::get(F4, 16.0));
  ClipXYZ = Output(B.CreateFPToSI(P, I4), "xyz2");

  StandardOutputs.push_back(Position);
  for (GlobalVariable *GV : StandardOutputs) {
    auto *SI = cast<StoreInst>(GV->user_back());
    Value *V = SI->getValueOperand();
    SI->eraseFromParent();
    RecursivelyDeleteTriviallyDeadInstructions(V);
    GV->eraseFromParent();
  }
}

/// The variant of a program with standard outputs that clips, <name>_clip: it
/// leaves out (ADC) each triangle with a vertex outside the guard band or the
/// depth range, and keeps the positions before the division by w; when it
/// has left one out, VUEntryLowering calls the clipper after the batch.
void Adapter::addClipVariant() {
  // The clipper's memory: the planes, the corners, two polygons, a packet
  // and its loop's counters.
  constexpr unsigned ClipQW = 6 + 9 + 2 * 9 + 10 + 1;
  // Half the range of the GS's coordinates (0 to 4096), less a margin.
  constexpr double Guard = 2044.0, Middle = 2048.0;
  Entry->addFnAttr("vu-clip-room", utostr(ClipQW));
  ValueToValueMapTy VMap;
  Function *F = CloneFunction(Entry, VMap);
  F->setName(Entry->getName() + "_clip");
  F->addFnAttr("vu-clipper", Clipper->getName());

  auto *XYZ = cast<StoreInst>(VMap[ClipXYZ]);
  Value *P = VMap[ClipP];
  IRBuilder<> B(XYZ);
  FastMathFlags FMF;
  FMF.setFast();
  B.setFastMathFlags(FMF);
  auto *F4 = FixedVectorType::get(B.getFloatTy(), 4);
  Type *I16 = B.getInt16Ty();
  // The clip volume in the coordinates after the viewport, as -w .. w:
  // p * scale + w * move. z is 0 .. w before the viewport.
  auto Load = [&](StringRef Name) -> Value * {
    return B.CreateLoad(F4, M.getNamedGlobal(Name));
  };
  Value *VS = Load("viewport_scale"), *VM = Load("viewport_move");
  auto Const = [&](double V) { return ConstantFP::get(B.getFloatTy(), V); };
  Value *RZ = B.CreateFDiv(Const(2.0), B.CreateExtractElement(VS, 2));
  Value *MZ = B.CreateFSub(
      Const(-1.0), B.CreateFMul(B.CreateExtractElement(VM, 2), RZ));
  Constant *S = Const(1.0 / Guard), *O = Const(-Middle / Guard);
  Value *Scale =
      B.CreateInsertElement(ConstantVector::get({S, S, S, S}), RZ, 2);
  Value *Move = B.CreateInsertElement(ConstantVector::get({O, O, O, O}), MZ, 2);
  Value *V = B.CreateFAdd(
      B.CreateFMul(P, Scale),
      B.CreateFMul(B.CreateShuffleVector(P, {3, 3, 3, 3}), Move));
  B.CreateIntrinsic(Intrinsic::vu_clip, {}, {V, P});
  // 1 when one of the last three vertices is outside. Of w the GS reads bit
  // 15: 0x7fff or 0x8000.
  Value *Out = B.CreateIntrinsic(I16, Intrinsic::vu_fcand,
                                 {B.getInt32(0x3FFFF)});
  Value *W = B.CreateZExt(B.CreateNUWAdd(Out, B.getInt16(0x7FFF)),
                          B.getInt32Ty());
  XYZ->setOperand(0, B.CreateInsertElement(XYZ->getValueOperand(), W, 3));
  auto *Any = new GlobalVariable(M, I16, /*isConstant=*/false,
                                 GlobalValue::InternalLinkage,
                                 ConstantInt::get(I16, 0), "vu.clip.any",
                                 nullptr, GlobalValue::NotThreadLocal,
                                 VUAS::Private);
  Any->setMetadata("vu.carry", MDNode::get(Ctx, {}));
  Any->setMetadata("vu.clip.any", MDNode::get(Ctx, {}));
  B.CreateStore(B.CreateOr(B.CreateLoad(I16, Any), Out), Any);
  auto *Pos = new GlobalVariable(M, F4, /*isConstant=*/false,
                                 GlobalValue::ExternalLinkage, nullptr,
                                 "vu.clip.pos", nullptr,
                                 GlobalValue::NotThreadLocal, VUAS::Output);
  Pos->setMetadata("vu.output",
                   MDNode::get(Ctx, {ConstantAsMetadata::get(ConstantInt::get(
                                         Type::getInt32Ty(Ctx), 0)),
                                     MDString::get(Ctx, "clip")}));
  B.CreateStore(P, Pos);
}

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

/// The functions of a compute program that does its own buffers and packets.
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
  // their operands are known (a constant mask). The copies in vu.hlsli's own
  // functions are left; those are not used, and go away.
  SmallVector<Function *, 2> Callers(Entries);
  if (Clipper)
    Callers.push_back(Clipper);
  for (bool Changed = true; Changed;) {
    Changed = false;
    SmallVector<CallBase *, 8> Calls;
    for (Function *F : Callers)
      for (Instruction &I : instructions(F))
        if (auto *CB = dyn_cast<CallBase>(&I))
          if (Function *Callee = CB->getCalledFunction();
              Callee && !Callee->isDeclaration())
            Calls.push_back(CB);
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
          !is_contained(Callers, CI->getFunction()))
        continue;
      bool InClipper = CI->getFunction() == Clipper;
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
      if (InClipper && (Name == "lq" || Name == "sq")) {
        // A quadword of VU data memory, by its number, for the clipper: a
        // plain load or store, which VULowerMemory makes LQ, SQ or ILW of.
        bool Load = Name == "lq";
        Value *At = B.CreateZExtOrTrunc(CI->getArgOperand(Load ? 0 : 1),
                                        B.getInt16Ty());
        Value *Ptr =
            B.CreateIntToPtr(B.CreateShl(At, 4), PointerType::get(Ctx, 0));
        if (Load)
          R = B.CreateLoad(F4, Ptr);
        else
          B.CreateStore(CI->getArgOperand(0), Ptr);
      } else if (Name == "clip" && CI->arg_size() == 2) {
        // clip(float3 v, float w): w is read from field w.
        B.CreateIntrinsic(
            Intrinsic::vu_clip, {},
            {Vec4(CI->getArgOperand(0)),
             B.CreateInsertElement(PoisonValue::get(F4), CI->getArgOperand(1),
                                   uint64_t(3))});
      } else if (Name == "fcand_tri" && CI->arg_size() == 0) {
        // vu::clipped_triangle(): the triangle of a strip that ends at this
        // vertex. Strips: the last three judgements. Indexed, the vertices
        // are judged in the order of the inputs: this one's, and the gather
        // ORs the ADC of XYZ2 over the index and the two before
        // (vu-gather-adc, VUEntryLowering).
        bool Ix = Indexed && Vertex;
        if (Ix)
          Entry->addFnAttr("vu-gather-adc");
        R = B.CreateZExt(B.CreateIntrinsic(B.getInt16Ty(), Intrinsic::vu_fcand,
                                           {B.getInt32(Ix ? 0x3F : 0x3FFFF)}),
                         CI->getType());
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
      } else if (Name == "uniforms_at" && CI->arg_size() == 1 && !Vertex) {
        B.CreateIntrinsic(
            Intrinsic::vu_uniforms_at, {},
            {B.CreateZExtOrTrunc(CI->getArgOperand(0), B.getInt16Ty())});
      } else if (Intrinsic::ID ID = getControlIntrinsic(Name, CI->arg_size())) {
        if (Vertex && !InClipper) {
          error("vu::" + Name +
                ": a vertex program's buffers and GIF packets " +
                "are made by the compiler");
          R = CI->getType()->isVoidTy() ? nullptr
                                        : PoisonValue::get(CI->getType());
        } else if (ID != Intrinsic::vu_xitop && !CPU.empty() && CPU != "vu1") {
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
      error("a VU program is a vertex or compute shader, not " + Stage);
      return;
    }
  }
  Vertex = Entries.empty();
  if (Vertex) {
    Entries = VertexEntries;
  } else {
    // A vertex shader beside a compute program is a function that the program
    // calls: clang's entry for it, which reads its inputs and writes its
    // outputs, goes away.
    for (Function *F : VertexEntries)
      F->eraseFromParent();
    for (GlobalVariable &GV : make_early_inc_range(M.globals()))
      if (GV.getAddressSpace() == SPVInput ||
          GV.getAddressSpace() == SPVOutput) {
        GV.removeDeadConstantUsers();
        if (GV.use_empty())
          GV.eraseFromParent();
      }
  }
  if (Entries.empty())
    return;
  Entry = Entries[0];
  if (Vertex && Entries.size() > 1)
    error("one vertex shader per module");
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

  if (Vertex && !Indexed)
    for (Function &F : M)
      if (!F.isDeclaration() && F.getName().starts_with("_ZN2vu12__clip_batchE"))
        Clipper = &F;

  dropConvergence();
  lowerCBuffers(SrcDL);
  lowerInputsOutputs();
  lowerStatics(SrcDL);
  lowerResources();
  lowerIntrinsics();
  lowerVUFunctions();
  lowerStandardOutputs();

  for (Function *F : Entries) {
    F->removeFnAttr("hlsl.shader");
    F->removeFnAttr("hlsl.numthreads");
    F->addFnAttr("vu-entry", Vertex ? "vertex" : "compute");
    F->addFnAttr("vu-header-prefix", HeaderPrefix);
  }
  if (BufferQW)
    Entry->addFnAttr("vu-buffer-qw", utostr(BufferQW));
  if (Indexed && Vertex)
    Entry->addFnAttr("vu-indexed", utostr(Indexed));
  if (Contexts && Vertex)
    Entry->addFnAttr("vu-contexts", utostr(Contexts));
  if (SpillQW)
    for (Function &F : M)
      if (!F.isDeclaration())
        F.addFnAttr("vu-spill-qw", utostr(SpillQW));
  for (Function &F : M) {
    if (F.isDeclaration())
      continue;
    // The other functions are inlined into the entry (VUEntryLowering).
    if (!is_contained(Entries, &F))
      F.setLinkage(GlobalValue::InternalLinkage);
    F.removeFnAttr("target-cpu");
    F.removeFnAttr("target-features");
    if (!CPU.empty())
      F.addFnAttr("target-cpu", CPU);
  }
  if (Clipper && ClipXYZ && !Failed)
    addClipVariant();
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
