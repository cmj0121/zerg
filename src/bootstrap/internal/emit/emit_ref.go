package emit

// This file carries the Phase 1d iteration-2 additions to the C backend: value
// COPY semantics (U2) and the refcounted heap box Ref[T] (U3). The whole surface
// is additive and gated on non-POD types: a value-only program (every numbered
// example — int/float/bool/str) transitively holds no Ref, so nothing here fires
// and its emitted C stays byte-identical to Phase 0.
//
// The model:
//   - A type is POD ("plain old data") when it transitively holds no Ref. A POD
//     value copies with a bare C '=' at every bind/param/return — unchanged.
//   - A Ref[T] value is a 'void*' to a zrt_ref_alloc'd header+payload. Copying an
//     existing Ref retains (zrt_ref_copy); dropping one releases (zrt_release);
//     the last holder frees it exactly once. Constructing one moves (no retain).
//   - A non-POD struct gets a generated zg_copy_<T> (retain inner Refs) and
//     zg_drop_<T> (release inner Refs, reverse field order).
//
// Copy-vs-move: copying an lvalue (an Ident/Field naming existing storage) retains;
// a fresh producer (a constructor/call rvalue) is moved, so a newly built Ref is
// not double-counted.

import (
	"fmt"
	"sort"
	"strings"

	"github.com/cmj0121/zerg/src/bootstrap/internal/ast"
	"github.com/cmj0121/zerg/src/bootstrap/internal/mono"
	"github.com/cmj0121/zerg/src/bootstrap/internal/sema"
	"github.com/cmj0121/zerg/src/bootstrap/internal/token"
	"github.com/cmj0121/zerg/src/bootstrap/internal/types"
)

// --- POD-ness (structural) ----------------------------------------------------

// containsRef reports whether a type transitively holds a Ref[T] (or a channel,
// also a ref type). Such a type is NOT plain-old-data: copying it must retain and
// dropping it must release. Every primitive, str, and ptr — and any struct/tuple/
// array built only from those — is POD, so its copy is a bare C '='.
func (e *emitter) containsRef(t sema.Type) bool {
	// A str is non-POD exactly when the program is str-managed (S2): then every str is a
	// refcounted cell whose copy retains and whose drop releases. In an unmanaged program
	// str stays plain-old-data (a bare const char* literal), so nothing here fires and the
	// emitted C is byte-identical.
	if t != nil && t.Kind() == types.KStr {
		return e.strManaged
	}
	switch x := t.(type) {
	case *types.Ref:
		return true
	case *types.List:
		// a list is NEVER plain-old-data: even a list[int] owns a heap buffer, so a bare
		// C `=` would alias it and double-free at the two holders' scope exits. It must
		// always flow through zrt_list_copy / zrt_list_drop (docs/code/collections.md).
		return true
	case *types.Map:
		// a map is NEVER plain-old-data (like a list): even a map[int,int] owns heap
		// storage, so it must always flow through zrt_map_copy / zrt_map_drop.
		return true
	case *types.Chan:
		// a channel is a ref type per memory.md: copying a handle retains it and dropping
		// one releases it, and for a send-capable handle that release is what closes the
		// channel. A bare C `=` would lose the count and the channel would never close.
		return true
	case *types.Tuple:
		for _, el := range x.Elems {
			if e.containsRef(el) {
				return true
			}
		}
	case *types.Array:
		return e.containsRef(x.Elem)
	case *types.Opt:
		// An `Opt[T]` whose T is a cyclic nominal is a nullable heap BOX (`void*`, None≡NULL,
		// §5 carrier bypass), so it is a non-POD leaf: copy retains and drop releases the
		// cell, and — crucially — it does NOT recurse into T, which is what makes containsRef
		// terminate on a recursive type (the pre-S1 recursion looped forever, the crash).
		if e.isCyclicNominal(x.Elem) {
			return true
		}
		return e.containsRef(x.Elem)
	case *types.Struct:
		// Consult the boxing marks (S1): a Boxed field is a cell (non-POD leaf) and is NOT
		// recursed into, so a recursive type terminates. Every back edge is a boxed slot, so
		// the remaining non-boxed recursion is a DAG and always terminates.
		if ti := e.prog.StructInstance(x); ti != nil {
			for _, f := range ti.Fields {
				if f.Boxed || e.containsRef(f.Type) {
					return true
				}
			}
			return false
		}
		for _, ft := range structFieldTypes(x) {
			if e.containsRef(ft) {
				return true
			}
		}
	case *types.Enum:
		if ti := e.prog.EnumInstance(x); ti != nil {
			for _, v := range ti.Variants {
				for i, pt := range v.Payload {
					if v.Boxed[i] || e.containsRef(pt) {
						return true
					}
				}
			}
			return false
		}
		for _, pt := range enumPayloadTypes(x) {
			if e.containsRef(pt) {
				return true
			}
		}
	}
	return false
}

// isCyclicNominal reports whether a type is a specialized nominal struct/enum that
// takes part in a type-graph cycle (S1, prog.CyclicTypes). An `Opt` over such a type
// lowers to a nullable box rather than the optional carrier, and it is a non-POD leaf.
func (e *emitter) isCyclicNominal(t sema.Type) bool {
	if name, ok := e.prog.TypeName(t); ok {
		return e.prog.CyclicTypes[name]
	}
	return false
}

// isBoxedOpt reports whether a type is an `Opt[T]` with T a cyclic nominal — the
// nullable-box shape (`void*`, None≡NULL) the carrier bypass lowers (S1 §5). Its value
// IS a Ref[T] cell, so it flows through the Ref copy/drop arms.
func (e *emitter) isBoxedOpt(t sema.Type) bool {
	o, ok := t.(*types.Opt)
	return ok && e.isCyclicNominal(o.Elem)
}

// boxPayloadType is the payload type stored inside a boxed slot's cell: an `Opt[T]`
// slot boxes the underlying T (None≡NULL), a direct-nominal slot boxes the nominal
// itself. This is the type keyed into the refnew helper table and read back on deref.
func boxPayloadType(t sema.Type) sema.Type {
	if o, ok := t.(*types.Opt); ok {
		return o.Elem
	}
	return t
}

// boxDeref reads the payload of a boxed slot cell (`place`, a `void*`) as an lvalue of
// the payload type — the same deref a Ref reader uses. A boxed match binding and a
// force-through-box both read through this.
func (e *emitter) boxDeref(place string, payloadT sema.Type) string {
	return fmt.Sprintf("(*(%s*)zrt_ref_payload(%s))", e.ctype(payloadT), place)
}

// structFieldTypes returns a use-site struct's field types with the struct's
// generic parameters bound to its type arguments, so 'Box[Ref[int]]' reads its
// field as 'Ref[int]'.
func structFieldTypes(s *types.Struct) []sema.Type {
	if s.Def == nil || s.Def.Struct == nil {
		return nil
	}
	sub := paramSub(s.Def.Params, s.Args)
	out := make([]sema.Type, 0, len(s.Def.Struct.Fields))
	for _, f := range s.Def.Struct.Fields {
		out = append(out, sema.Substitute(f.Type, sub, nil))
	}
	return out
}

// enumPayloadTypes returns a use-site enum's payload types with its generic
// parameters bound to its type arguments.
func enumPayloadTypes(e *types.Enum) []sema.Type {
	if e.Def == nil || e.Def.Enum == nil {
		return nil
	}
	sub := paramSub(e.Def.Params, e.Args)
	var out []sema.Type
	for _, v := range e.Def.Enum.Variants {
		for _, pt := range v.Payload {
			out = append(out, sema.Substitute(pt, sub, nil))
		}
	}
	return out
}

// paramSub builds the substitution binding a nominal type's declared parameters to
// its use-site type arguments.
func paramSub(params []*types.Param, args []sema.Type) map[string]sema.Type {
	if len(params) == 0 || len(args) == 0 {
		return nil
	}
	sub := map[string]sema.Type{}
	for i, p := range params {
		if i < len(args) {
			sub[p.Name] = args[i]
		}
	}
	return sub
}

// --- runtime pre-pass ---------------------------------------------------------

// prepareRuntime scans the program for Ref use before the header is printed. It
// sets needsRuntime (so "zergrt.h" is included and the runtime linked) and collects
// the distinct element types of every Ref construction, each of which needs a
// zg_refnew_<n> allocation helper. It leaves needsRuntime untouched for a value-only
// program, keeping that program byte-identical.
func (e *emitter) prepareRuntime() {
	e.refnewIdx = map[string]int{}
	// Decide str management FIRST (S2): programUsesRef (below) consults containsRef, which
	// treats str as non-POD exactly when e.strManaged is set, so the flag must be settled
	// before any POD-ness question is asked. A program that produces a heap string manages
	// ALL its strings as cells and needs the runtime; one that produces none leaves str a
	// bare const char* and stays byte-identical.
	e.strManaged = e.programProducesHeapStr()
	if e.strManaged {
		e.needsRuntime = true
	}
	if e.programUsesRef() || e.programUsesRuntimeStmt() {
		e.needsRuntime = true
	}
	// Concurrency is the gate a program links the scheduler from: a `spawn` or a channel
	// pulls it in, and implies the runtime. A program with neither leaves it false and
	// links nothing new.
	if e.programUsesConcurrency() {
		e.concurrency = true
		e.needsRuntime = true
	}
	// Number the channel receive element types and detect channel-handle drops, BEFORE the
	// Result prepass: each of those element types needs a `Result[T]` carrier, and for a
	// select recv arm — whose bind is declared into the arm's scope rather than recorded as
	// an expression type — this pass is the only place that type is known.
	e.prepareChannels()
	e.rejectOutOfSubset()
	// Number the general Result/Either/optional carriers (Phase 1f U0). Sets
	// needsResult/needsRuntime only when a carrier is found.
	e.prepareResults()
	// Number the tuple value shapes (completeness iteration 2, U2), after the Result
	// prepass so a tuple's element ctype (which a Result carrier may influence) is
	// settled. Leaves the tuple map empty for a program with no tuple value.
	e.prepareTuples()
	// Detect whether the program materializes a range value, so the shared zg_range
	// carrier typedef is emitted. Leaves needsRange false for a program that uses no
	// range value (including a pure `v in lo..hi` membership), which stays byte-identical.
	e.prepareRange()
	// Detect whether the program holds a function as a value, so the shared function
	// pointer typedef is emitted ahead of the declarations that name it.
	e.prepareFnValues()
	// Number the list instances (docs/code/collections.md), keyed by element type. Leaves
	// the list map empty for a program with no list value, which stays byte-identical.
	e.prepareLists()
	// A program that imports io (lowers a write intrinsic) or that carries a
	// Result[nil] in any signature (e.g. a bundled io function) needs the runtime:
	// the io primitives ride in the always-linked sys.c, and Result[nil] spells
	// zrt_result_nil from zergrt.h. A program with neither leaves needsRuntime as it
	// was, so it stays byte-identical.
	if e.programUsesIO() {
		e.needsIO = true
		e.needsRuntime = true
	}
	if e.programUsesSysFloor() {
		e.needsRuntime = true
	}
	if e.programUsesFormat() {
		e.needsFormat = true
		e.needsRuntime = true
	}
	if e.programUsesResultNil() {
		e.needsRuntime = true
	}
	// A built-in error value (`ValueError(...)`, a raised/bound Err, `err.message()`, or an
	// `is <Kind>` test) lowers to a `zrt_err` from zergrt.h, so it needs the runtime even
	// when the program registers no Result carrier (GRAMMAR group 8).
	if e.programUsesErr() {
		e.needsRuntime = true
	}
	// Concatenating two strings calls zrt_str_concat, which rides in the always-linked
	// fmt.c, so the program needs the runtime. A str comparison lowers to strcmp and
	// needs nothing beyond <string.h>.
	if e.programUsesStrConcat() {
		e.needsRuntime = true
	}
	// A capturing closure allocates its environment box through the runtime allocator.
	for _, lam := range e.info.Lambdas {
		if len(lam.Captures) > 0 {
			e.needsRuntime = true
			break
		}
	}
	// `for c in s` decodes the str's runes over the runtime (zrt_str_runes + a list).
	if e.info.StrForIn {
		e.needsRuntime = true
	}
	// A conversion that can fail calls a zrt_conv_* helper, which raises OverflowError
	// through zrt_abort. A program whose conversions are all lossless emits plain casts
	// and stays byte-identical.
	if e.programUsesCheckedConv() {
		e.needsRuntime = true
	}
	// The same for an arithmetic operation that can overflow or divide by zero.
	if e.programUsesCheckedArith() {
		e.needsRuntime = true
	}
	// Deterministically number the Ref construction element types (sorted by their
	// source spelling), so the emitted helper names are stable run to run.
	seen := map[string]sema.Type{}
	for node, t := range e.info.ExprTypes {
		call, ok := node.(*ast.Call)
		if !ok || !e.isRefConstruction(call) {
			continue
		}
		if ref, ok := t.(*types.Ref); ok && ref.Elem != nil {
			seen[ref.Elem.String()] = ref.Elem
		}
	}
	// S1: every boxed slot's cell needs its own zg_refnew_<n> (alloc) and zg_refdrop_<n>
	// (the payload's drop thunk). A boxed enum payload boxes its nominal directly; a boxed
	// `Opt` field (and any `Opt[cyclic]` value, whose Some-coercion boxes the payload) boxes
	// the underlying element. Register each so the construction/coercion sites resolve.
	for _, ti := range e.prog.Types {
		for _, f := range ti.Fields {
			if f.Boxed {
				pt := boxPayloadType(f.Type)
				seen[pt.String()] = pt
			}
		}
		for _, v := range ti.Variants {
			for i, pt := range v.Payload {
				if v.Boxed[i] {
					seen[pt.String()] = pt
				}
			}
		}
	}
	for _, t := range e.info.BindTypes {
		if e.isBoxedOpt(t) {
			el := t.(*types.Opt).Elem
			seen[el.String()] = el
		}
	}
	for _, t := range e.info.ExprTypes {
		if e.isBoxedOpt(t) {
			el := t.(*types.Opt).Elem
			seen[el.String()] = el
		}
	}
	keys := make([]string, 0, len(seen))
	for k := range seen {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for i, k := range keys {
		e.refnewIdx[k] = i
		e.refnewElems = append(e.refnewElems, seen[k])
	}
}

// programUsesRuntimeStmt reports whether the program contains a `defer`, `with`, or
// `raise` — statements that drive the runtime cleanup/abort machinery even when no
// Ref is present, so the emitted C must include and link the runtime.
func (e *emitter) programUsesRuntimeStmt() bool {
	for _, inst := range e.prog.Funcs {
		found := false
		walkStmts(inst.Origin.Body, func(s ast.Stmt) {
			switch s.(type) {
			case *ast.DeferStmt, *ast.WithStmt, *ast.RaiseStmt:
				found = true
			}
		})
		if found {
			return true
		}
	}
	return false
}

// ioIntrinsicNames are the stdlib `io` syscall floor intrinsics — the leaves of a
// bundled io function: the write leaf and the whole-file open/read/close leaves.
var ioIntrinsicNames = map[string]bool{
	"__zrt_write":       true,
	"__zrt_open":        true,
	"__zrt_read":        true,
	"__zrt_read_all":    true,
	"__zrt_map_fd":      true,
	"__zrt_close":       true,
	"__zrt_open_write":  true,
	"__zrt_write_bytes": true,
}

// sysFloorIntrinsics are the non-io runtime floor leaves other bundled stdlib modules
// lower onto — `time`'s clock, `os`'s environment and process leaves, `fs`'s directory
// leaves, and `math`'s truncation. They ride in the always-linked
// runtime — sys.c for most of them, and the zergrt.h inline over conv.c for `__zrt_trunc`
// — so a program that lowers one needs the runtime, but not the io-specific NeedsIO flag.
var sysFloorIntrinsics = map[string]bool{
	"__zrt_time_unix":     true,
	"__zrt_time_mono":     true,
	"__zrt_trunc":         true,
	"__zrt_platform":      true,
	"__zrt_arch":          true,
	"__zrt_exe_path":      true,
	"__zrt_getenv":        true,
	"__zrt_has_env":       true,
	"__zrt_set_env":       true,
	"__zrt_del_env":       true,
	"__zrt_isatty":        true,
	"__zrt_exit":          true,
	"__zrt_exists":        true,
	"__zrt_remove":        true,
	"__zrt_exec":          true,
	"__zrt_listdir":       true,
	"__zrt_path_kind":     true,
	"__zrt_real_path":     true,
	"__zrt_mkdir":         true,
	"__zrt_proc_spawn":    true,
	"__zrt_proc_open3":    true,
	"__zrt_proc_wait":     true,
	"__zrt_proc_start":    true,
	"__zrt_proc_wait_for": true,
	"__zrt_proc_kill":     true,
	"__zrt_mkdtemp":       true,
	"__zrt_remove_dir":    true,
}

// schedFloorIntrinsics are the runtime floor leaves that ride in sched.c rather than in the
// always-linked sys.c — today the timer leaf the stdlib `time` timers park on. sched.c is
// linked ONLY under the Concurrency manifest flag, so lowering one of these must set
// Concurrency (which implies NeedsRuntime): recording it as a sys floor leaf instead would
// emit a call to a symbol the link line does not carry.
var schedFloorIntrinsics = map[string]bool{
	"__zrt_sleep_ns": true,
}

// strProducingIntrinsics are the sys-floor leaves that return a FRESH str cell
// (sys.c's sys_str_cell) — the os `env`/`platform`/`arch` leaves. Lowering one makes the
// program's str management active, so the cell is retained/released instead of leaked.
var strProducingIntrinsics = map[string]bool{
	"__zrt_getenv":    true,
	"__zrt_platform":  true,
	"__zrt_arch":      true,
	"__zrt_exe_path":  true,
	"__zrt_real_path": true,
	"__zrt_mkdtemp":   true,
}

// programCallsIntrinsic reports whether the program lowers any intrinsic whose spelling
// is in names. A shadowed spelling (info.Refs records a user binding of that name) is
// left to the ordinary call path, so it does not count. This is the shared scan behind
// the per-category predicates (io floor, sys floor, str-producing) — the shadow-skip
// rule lives here once instead of in each caller.
func (e *emitter) programCallsIntrinsic(names map[string]bool) bool {
	for node := range e.info.ExprTypes {
		call, ok := node.(*ast.Call)
		if !ok {
			continue
		}
		id, ok := call.Callee.(*ast.Ident)
		if !ok {
			continue
		}
		if _, shadowed := e.info.Refs[id]; shadowed {
			continue
		}
		if names[id.Name] {
			return true
		}
	}
	return false
}

// programUsesSysFloor reports whether the program lowers a non-io sys-floor intrinsic, so
// the runtime is linked. A shadowed spelling is left to the ordinary call path.
func (e *emitter) programUsesSysFloor() bool {
	return e.programCallsIntrinsic(sysFloorIntrinsics)
}

// programUsesSchedFloor reports whether the program lowers a scheduler-floor intrinsic, so
// the scheduler translation units are linked. A shadowed spelling is left to the ordinary
// call path.
func (e *emitter) programUsesSchedFloor() bool {
	return e.programCallsIntrinsic(schedFloorIntrinsics)
}

// programUsesIO reports whether the program lowers a stdlib `io` syscall intrinsic —
// the leaf of a bundled io function. A shadowed spelling is left to the ordinary call
// path (info.Refs records the user binding), so it does not count as an io use.
func (e *emitter) programUsesIO() bool {
	return e.programCallsIntrinsic(ioIntrinsicNames)
}

// programUsesResultNil reports whether any Result[nil] value appears in the program
// — as a function signature (return/parameter), or as the type of any expression or
// binding (A12: a `guard { void }` / if-expr / block-expr yielding Result[nil]). Such
// a value is spelled zrt_result_nil, which needs the runtime header even when the
// program registers no general carrier. isResultNil matches only Either[nil, Err], so
// a value-only program has none and stays byte-identical.
func (e *emitter) programUsesResultNil() bool {
	for _, sig := range e.info.Funcs {
		if isResultNil(sig.Ret) {
			return true
		}
		for _, p := range sig.Params {
			if isResultNil(p) {
				return true
			}
		}
	}
	for _, t := range e.info.ExprTypes {
		if isResultNil(t) {
			return true
		}
	}
	for _, t := range e.info.BindTypes {
		if isResultNil(t) {
			return true
		}
	}
	return false
}

// programUsesRef reports whether any binding, expression, or function signature in
// the program has a type that transitively holds a Ref — the single trigger that
// pulls in the runtime for value-copy/refcount code.
func (e *emitter) programUsesRef() bool {
	for _, t := range e.info.BindTypes {
		if e.containsRef(t) {
			return true
		}
	}
	for _, t := range e.info.ExprTypes {
		if e.containsRef(t) {
			return true
		}
	}
	for _, sig := range e.info.Funcs {
		if e.containsRef(sig.Ret) {
			return true
		}
		for _, p := range sig.Params {
			if e.containsRef(p) {
				return true
			}
		}
	}
	return false
}

// isRefConstruction reports whether a call is a 'Ref(v)' / 'Ref[T](v)' box
// construction (as opposed to 'deref' or any other call): its callee is the
// unshadowed builtin name 'Ref'. A shadowing binding records the callee in
// info.Refs, so its presence there means the name is a user symbol, not the builtin.
func (e *emitter) isRefConstruction(n *ast.Call) bool {
	switch c := n.Callee.(type) {
	case *ast.Ident:
		_, shadowed := e.info.Refs[c]
		return c.Name == "Ref" && !shadowed
	case *ast.Bracket:
		id, ok := c.Base.(*ast.Ident)
		if !ok {
			return false
		}
		_, shadowed := e.info.Refs[id]
		return id.Name == "Ref" && !shadowed
	}
	return false
}

// isDerefCall reports whether a call is the unshadowed 'deref(r)' reader.
func (e *emitter) isDerefCall(n *ast.Call) bool {
	id, ok := n.Callee.(*ast.Ident)
	if !ok {
		return false
	}
	_, shadowed := e.info.Refs[id]
	return id.Name == "deref" && !shadowed
}

// --- builtin call emit --------------------------------------------------------

// builtinCallEmit lowers the Phase 1d Ref builtins. A construction 'Ref(v)' becomes
// a call to the per-element zg_refnew_<n> helper (which allocates, stores v, and
// returns the box); 'deref(r)' reads the payload back through zrt_ref_payload.
func (e *emitter) builtinCallEmit(n *ast.Call) (string, bool) {
	switch {
	case e.isRefConstruction(n):
		ref, _ := e.cur.ExprType(e.info, n).(*types.Ref)
		arg := ""
		if len(n.Args) == 1 {
			arg = e.copyValue(ref.Elem, n.Args[0].Value)
		}
		return fmt.Sprintf("%s(%s)", e.refnewName(ref.Elem), arg), true
	case e.isDerefCall(n):
		if len(n.Args) != 1 {
			return "0", true
		}
		elem := e.cur.ExprType(e.info, n)
		arg := e.expr(n.Args[0].Value)
		// A fresh-container index (`deref({…}[k])`, `deref([…][i])`) hands deref an OWNED
		// Ref copy with no other holder — the materialized-base fieldCopy — so reading its
		// payload and dropping it on the floor leaks the box (balance 1). Read the payload
		// into a value, THEN release the transient box, so it is freed exactly once. A
		// non-POD payload (Ref-of-Ref) is left on the plain read (the value would need its
		// own retain before the release); it is exotic and keeps the prior behaviour.
		if !e.containsRef(elem) && e.producesOwnedTransientRef(n.Args[0].Value) {
			box := e.freshName("drefbox")
			val := e.freshName("drefval")
			ct := e.ctype(elem)
			return fmt.Sprintf("({ void *%s = %s; %s %s = (*(%s*)zrt_ref_payload(%s)); zrt_release(%s); %s; })",
				box, arg, ct, val, ct, box, box, val), true
		}
		return fmt.Sprintf("(*(%s*)zrt_ref_payload(%s))", e.ctype(elem), arg), true
	}
	if s, ok := e.atomicIntrinsicEmit(n); ok {
		return s, true
	}
	if s, ok := e.fileIntrinsicEmit(n); ok {
		return s, true
	}
	if s, ok := e.sysIntrinsicEmit(n); ok {
		return s, true
	}
	if s, ok := e.schedIntrinsicEmit(n); ok {
		return s, true
	}
	return e.writeIntrinsicEmit(n)
}

// schedIntrinsicEmit lowers the scheduler-floor intrinsics — today the `time` timer leaf —
// to their sched.c primitive. It is separate from sysIntrinsicEmit because the two differ in
// where they ride and therefore in what a program that calls one has to link: sched.c comes
// in only under the Concurrency manifest flag, which programUsesSchedFloor sets. A shadowed
// name is left to the ordinary call path.
func (e *emitter) schedIntrinsicEmit(n *ast.Call) (string, bool) {
	id, ok := n.Callee.(*ast.Ident)
	if !ok || len(n.Args) != 1 {
		return "", false
	}
	if _, shadowed := e.info.Refs[id]; shadowed {
		return "", false
	}
	if id.Name != "__zrt_sleep_ns" {
		return "", false
	}
	return fmt.Sprintf("zrt_sleep_ns(%s)", e.expr(n.Args[0].Value)), true
}

// sysIntrinsicEmit lowers the non-io sys-floor intrinsics the stdlib drives — the `time`
// clock leaves, the `os` process/platform leaves, and `math`'s truncation — each to its
// always-linked runtime primitive: sys.c for all of them but `__zrt_trunc`, whose primitive
// is the zergrt.h inline over conv.c. A shadowed name is left to the ordinary call path.
func (e *emitter) sysIntrinsicEmit(n *ast.Call) (string, bool) {
	id, ok := n.Callee.(*ast.Ident)
	if !ok {
		return "", false
	}
	if _, shadowed := e.info.Refs[id]; shadowed {
		return "", false
	}
	if len(n.Args) == 0 {
		switch id.Name {
		case "__zrt_time_unix":
			return "((int64_t)zrt_time_unix())", true
		case "__zrt_time_mono":
			return "((int64_t)zrt_time_mono())", true
		case "__zrt_platform":
			return "zrt_platform()", true
		case "__zrt_arch":
			return "zrt_arch()", true
		case "__zrt_exe_path":
			return "zrt_exe_path()", true
		}
		return "", false
	}
	if len(n.Args) == 1 {
		arg := e.expr(n.Args[0].Value)
		switch id.Name {
		case "__zrt_getenv":
			return fmt.Sprintf("zrt_getenv(%s)", arg), true
		case "__zrt_has_env":
			return fmt.Sprintf("zrt_has_env(%s)", arg), true
		case "__zrt_del_env":
			return fmt.Sprintf("zrt_del_env(%s)", arg), true
		case "__zrt_isatty":
			return fmt.Sprintf("zrt_isatty(%s)", arg), true
		case "__zrt_exit":
			return fmt.Sprintf("zrt_exit(%s)", arg), true
		case "__zrt_exists":
			return fmt.Sprintf("zrt_exists(%s)", arg), true
		case "__zrt_remove":
			return fmt.Sprintf("zrt_remove(%s)", arg), true
		case "__zrt_trunc":
			return fmt.Sprintf("zrt_trunc(%s)", arg), true
		}
	}
	if len(n.Args) == 2 {
		switch id.Name {
		case "__zrt_set_env":
			// void call used as a nil statement; both operands are borrowed str cells the
			// runtime copies into `environ`, so the caller keeps ownership of each.
			return fmt.Sprintf("zrt_set_env(%s, %s)", e.expr(n.Args[0].Value), e.expr(n.Args[1].Value)), true
		case "__zrt_proc_wait_for":
			return fmt.Sprintf("((int64_t)zrt_proc_wait_for(%s, %s))", e.expr(n.Args[0].Value), e.expr(n.Args[1].Value)), true
		case "__zrt_proc_kill":
			return fmt.Sprintf("zrt_proc_kill(%s, %s)", e.expr(n.Args[0].Value), e.expr(n.Args[1].Value)), true
		}
	}
	if len(n.Args) == 3 && id.Name == "__zrt_proc_start" {
		// the argv list and both paths are borrowed: the runtime reads them before it answers
		return fmt.Sprintf("((int64_t)zrt_proc_start(%s, %s, %s))",
			e.expr(n.Args[0].Value), e.expr(n.Args[1].Value), e.expr(n.Args[2].Value)), true
	}
	return "", false
}

// atomicIntrinsicEmit lowers the Phase 1f Atomic[int] intrinsics — `__zrt_atomic_load`
// / `_store` / `_swap` / `_add` / `_cas` — that the stdlib `atomic` module's leaves
// call. The first argument is the shared cell, a `Ref[int]` (a `void*` box); its int64
// payload pointer, `(int64_t*)zrt_ref_payload(box)`, is passed to the matching sys.c
// SC primitive, with any remaining int operands forwarded. A shadowed spelling defers
// to the ordinary call path, so the intrinsic never masks a user symbol.
func (e *emitter) atomicIntrinsicEmit(n *ast.Call) (string, bool) {
	id, ok := n.Callee.(*ast.Ident)
	if !ok {
		return "", false
	}
	if _, shadowed := e.info.Refs[id]; shadowed {
		return "", false
	}
	fn, ok := map[string]string{
		"__zrt_atomic_load":  "zrt_atomic_load",
		"__zrt_atomic_store": "zrt_atomic_store",
		"__zrt_atomic_swap":  "zrt_atomic_swap",
		"__zrt_atomic_add":   "zrt_atomic_add",
		"__zrt_atomic_cas":   "zrt_atomic_cas",
	}[id.Name]
	if !ok || len(n.Args) < 1 {
		return "", false
	}
	cell := fmt.Sprintf("(int64_t*)zrt_ref_payload(%s)", e.expr(n.Args[0].Value))
	args := []string{cell}
	for _, a := range n.Args[1:] {
		args = append(args, e.expr(a.Value))
	}
	return fmt.Sprintf("%s(%s)", fn, strings.Join(args, ", ")), true
}

// writeIntrinsicEmit lowers the io write intrinsic `__zrt_write(fd, s)` that the
// stdlib `io` module's write leaf calls, mapping it to the always-linked sys.c
// `zrt_write_str` primitive, cast to the intrinsic's int result. A name shadowed by a
// user binding (recorded in info.Refs) is left to the ordinary call path, so the
// intrinsic never masks a user symbol. (Decimal conversion is pure Zerg in io.zg.)
func (e *emitter) writeIntrinsicEmit(n *ast.Call) (string, bool) {
	id, ok := n.Callee.(*ast.Ident)
	if !ok || len(n.Args) != 2 {
		return "", false
	}
	if _, shadowed := e.info.Refs[id]; shadowed {
		return "", false
	}
	fd, val := e.expr(n.Args[0].Value), e.expr(n.Args[1].Value)
	switch id.Name {
	case "__zrt_write":
		return fmt.Sprintf("((int64_t)zrt_write_str(%s, %s))", fd, val), true
	case "__zrt_write_bytes":
		// void call used as a nil statement; the list is borrowed (read-only), so the
		// caller (io.write_file) keeps ownership and drops it as usual.
		return fmt.Sprintf("zrt_write_bytes(%s, %s)", fd, val), true
	}
	return "", false
}

// fileIntrinsicEmit lowers the io whole-file read floor — `__zrt_open(path)`,
// `__zrt_read(fd)`, `__zrt_read_all(fd)` and `__zrt_close(fd)` — that io.read_file drives.
// Each maps to its always-linked sys.c leaf: open/close cast to their int result, read
// yielding a list[byte] chunk. A shadowed name is left to the ordinary call path.
func (e *emitter) fileIntrinsicEmit(n *ast.Call) (string, bool) {
	id, ok := n.Callee.(*ast.Ident)
	if !ok || len(n.Args) != 1 {
		return "", false
	}
	if _, shadowed := e.info.Refs[id]; shadowed {
		return "", false
	}
	arg := e.expr(n.Args[0].Value)
	switch id.Name {
	case "__zrt_open":
		return fmt.Sprintf("((int64_t)zrt_open(%s))", arg), true
	case "__zrt_open_write":
		return fmt.Sprintf("((int64_t)zrt_open_write(%s))", arg), true
	case "__zrt_read":
		return fmt.Sprintf("zrt_read_fd(%s)", arg), true
	case "__zrt_read_all":
		return fmt.Sprintf("zrt_read_all(%s)", arg), true
	case "__zrt_map_fd":
		return fmt.Sprintf("zrt_map_fd(%s)", arg), true
	case "__zrt_close":
		return fmt.Sprintf("((int64_t)zrt_close(%s))", arg), true
	case "__zrt_exec":
		return fmt.Sprintf("((int64_t)zrt_exec(%s))", arg), true
	case "__zrt_listdir":
		return fmt.Sprintf("zrt_listdir(%s)", arg), true
	case "__zrt_path_kind":
		return fmt.Sprintf("zrt_path_kind(%s)", arg), true
	case "__zrt_real_path":
		return fmt.Sprintf("zrt_real_path(%s)", arg), true
	case "__zrt_mkdir":
		return fmt.Sprintf("zrt_mkdir(%s)", arg), true
	case "__zrt_mkdtemp":
		return fmt.Sprintf("zrt_mkdtemp(%s)", arg), true
	case "__zrt_remove_dir":
		return fmt.Sprintf("zrt_remove_dir(%s)", arg), true
	case "__zrt_proc_spawn":
		return fmt.Sprintf("((int64_t)zrt_proc_spawn(%s))", arg), true
	case "__zrt_proc_open3":
		return fmt.Sprintf("zrt_proc_open3(%s)", arg), true
	case "__zrt_proc_wait":
		return fmt.Sprintf("((int64_t)zrt_proc_wait(%s))", arg), true
	}
	return "", false
}

// refnewName is the allocation helper for a Ref whose payload is elem.
func (e *emitter) refnewName(elem sema.Type) string {
	return fmt.Sprintf("zg_refnew_%d", e.refnewIdx[elem.String()])
}

// --- copy insertion -----------------------------------------------------------

// copyValue renders the C for an expression used as a copied value at a bind,
// argument, or return site. A POD value copies with a bare '=' (byte-identical). A
// non-POD value that names existing storage (an lvalue Ident/Field) is retained or
// deep-copied so both holders own it; a fresh producer (a constructor/call rvalue)
// is moved unchanged, so a newly built Ref is not over-counted.
func (e *emitter) copyValue(typ sema.Type, x ast.Expr) string {
	base := e.expr(x)
	// A boxed nullable Opt (`Node?`) is a `void*` cell (S1): retain it when the value is
	// already of that boxed-Opt type and names storage (a shared box, both holders own it);
	// a bare-payload value (a Some-coercion `Node -> Node?`) or `nil` is boxed/nulled later
	// by wrapValue, so it is moved here. zrt_ref_copy tolerates a NULL (None) box.
	if e.isBoxedOpt(typ) {
		if xt := e.cur.ExprType(e.info, x); types.Identical(typ, xt) && e.namesStorage(x) {
			return fmt.Sprintf("zrt_ref_copy(%s)", base)
		}
		return base
	}
	if !e.containsRef(typ) || !e.namesStorage(x) {
		return base
	}
	// A managed str that names existing storage retains the cell so both holders own it
	// (S2). A fresh producer took the early return above and is moved, so a newly built
	// string is not over-counted.
	if typ.Kind() == types.KStr {
		return fmt.Sprintf("zrt_str_retain(%s)", base)
	}
	switch t := typ.(type) {
	case *types.Ref:
		return fmt.Sprintf("zrt_ref_copy(%s)", base)
	case *types.Enum:
		// a recursive/non-POD enum deep-copies through its generated value copy helper,
		// which retains each boxed payload cell (S1); mirrors the struct case below.
		return fmt.Sprintf("%s(%s)", e.copyHelperName(typ), base)
	case *types.List:
		// copying a list value that names existing storage deep-copies its buffer (each
		// element via the instance vtable), so the two holders never alias.
		return fmt.Sprintf("%s(%s)", e.listCopyFn(t), base)
	case *types.Chan:
		// copying a channel handle retains it; a send-capable handle (bidi/send-only) also
		// bumps the sender count, a receive-only handle does not. The count is what closes
		// the channel — the language has no explicit close — so this is the one copy in the
		// language whose meaning depends on the handle's direction.
		if t.Dir == types.ChanRecv {
			return fmt.Sprintf("zrt_chan_copy(%s)", base)
		}
		return fmt.Sprintf("zrt_chan_sender_copy(%s)", base)
	case *types.Struct:
		return fmt.Sprintf("%s(%s)", e.copyHelperName(typ), base)
	case *types.Opt:
		// a non-boxed Opt whose element is non-POD (a `str?`/`Ref[T]?`/`list[T]?`/…): its
		// carrier copies by value, and when present its payload is retained/deep-copied so
		// both holders own it. A boxed Opt took the isBoxedOpt arm above; a POD Opt (int?)
		// took the containsRef early return and copies with a bare `=` (byte-identical).
		return e.optFieldCopy(t, base)
	}
	e.unsupportedRef(x, typ)
	return base
}

// isLValueExpr reports whether an expression names existing storage (so copying it
// must retain), as opposed to producing a fresh value (which is moved). Only a bare
// identifier or a field access qualifies in this iteration.
func isLValueExpr(x ast.Expr) bool {
	switch x.(type) {
	case *ast.Ident, *ast.Field:
		return true
	}
	return false
}

// namesStorage extends isLValueExpr with a list index `xs[i]`, which borrows the
// element's slot storage: copying it must retain/deep-copy the element (so a `v :=
// xs[i]` owns an independent copy), while a transient read leaves the borrow alone.
// A non-list bracket (an array index, a type-arg bracket) is not treated as owned
// storage here, keeping every existing copy site byte-identical.
func (e *emitter) namesStorage(x ast.Expr) bool {
	if isLValueExpr(x) {
		return true
	}
	if br, ok := x.(*ast.Bracket); ok {
		switch e.cur.ExprType(e.info, br.Base).(type) {
		case *types.List, *types.Map:
			// Only an ADDRESSABLE container's index borrows its slot storage (listIndex/
			// mapIndex take the borrow branch), so copying it must retain/deep-copy. A FRESH
			// (rvalue) container's index took the materialized branch and ALREADY returned an
			// OWNED copy; retaining again would double-count (leak on the bound/argument path).
			// The base is storage only when it is itself an lvalue — a nested `xss[i][j]`'s
			// base `xss[i]` is a Bracket (already materialized to an owned copy), so it must
			// move, not retain.
			return isLValueExpr(br.Base)
		}
		return false
	}
	return false
}

// producesOwnedTransientRef reports whether an expression is a FRESH-base container
// index whose element is Ref-bearing — the exact shape for which listIndex/mapIndex
// return an OWNED copy (the materialized-base fieldCopy) rather than a borrow. A
// transient reader of such a value (deref) must release that owned copy after reading
// it, or the box leaks (balance 1). A named-base index is a borrow and must NOT be
// released here (the container still owns it).
func (e *emitter) producesOwnedTransientRef(x ast.Expr) bool {
	br, ok := x.(*ast.Bracket)
	if !ok || len(br.Elems) != 1 || isLValueExpr(br.Base) {
		return false
	}
	switch b := e.cur.ExprType(e.info, br.Base).(type) {
	case *types.List:
		return e.containsRef(b.Elem)
	case *types.Map:
		return e.containsRef(b.Val)
	}
	return false
}

// copyHelperName / dropHelperName name the generated per-type copy and drop
// helpers; the C type name (a specialized struct's mangled name) keys them, so they
// agree with the definitions emitted in emitRefHelpers.
func (e *emitter) copyHelperName(t sema.Type) string { return "zg_copy_" + e.ctype(t) }
func (e *emitter) dropHelperName(t sema.Type) string { return "zg_drop_" + e.ctype(t) }

// unsupportedRef records that a non-POD shape outside this iteration's supported
// set (bare Ref and struct-of-Ref) reached a copy/drop site, so the program fails
// to compile with a clear message rather than emitting a refcount-leaking '='.
func (e *emitter) unsupportedRef(at ast.Node, t sema.Type) {
	span := token.Span{}
	if at != nil {
		span = at.Span()
	}
	e.diags.Add(span, "copying a %s is not supported in Phase 1d iteration 2 (only Ref[T] and structs holding Refs)", t)
}

// --- generated helpers --------------------------------------------------------

// emitRefHelpers writes the per-type copy/drop helpers for every non-POD struct the
// program specializes, then the zg_refnew_<n> allocation helper for every Ref
// construction element type. They are emitted after the struct typedefs and before
// the function bodies, so a body can call them. A value-only program specializes no
// non-POD type and constructs no Ref, so this emits nothing.
func (e *emitter) emitRefHelpers() {
	// zg_ref_drop is the cleanup-stack thunk for a bare Ref local: it reads the
	// current pointer through the binding's slot and releases it unless a 'del'
	// nulled the slot. Registering the slot (not the value) lets a later 'del' or
	// reassignment change what the scope-exit release targets, so a Ref is freed
	// exactly once on every path (U4/U5).
	if e.programHasRefLocal() {
		e.line("static void zg_ref_drop(void *slot) {")
		e.indent++
		e.line("void **s = (void **)slot;")
		e.line("if (*s != NULL) { zrt_release(*s); }")
		e.indent--
		e.line("}")
		e.blank()
	}
	// zg_str_drop is the cleanup-stack thunk for a managed str local (S2): it releases the
	// current cell through the binding's slot unless a `del`/reassignment nulled it, so a
	// later `del` retargets the release and a str is freed exactly once on every path. It
	// mirrors zg_ref_drop for a `const char*` slot; emitted only for a str-managed program.
	if e.strManaged {
		e.line("static void zg_str_drop(void *slot) {")
		e.indent++
		e.line("const char **s = (const char **)slot;")
		e.line("if (*s != NULL) { zrt_str_release(*s); }")
		e.indent--
		e.line("}")
		e.blank()
	}
	// Forward-declare the list helpers before the struct helpers, so a struct with a
	// list field (whose zg_copy_ references zg_listcopy_<n>) resolves; the definitions
	// follow after the struct helpers, where a list-of-struct's element thunk can see
	// the struct's own zg_copy_.
	e.emitListForwardDecls()
	for _, ti := range e.prog.Types {
		if !e.tiContainsRef(ti) {
			continue
		}
		if ti.IsEnum {
			// A non-POD enum (a boxed recursive payload, S1, or a Ref/str payload) gets its
			// own generated copy/drop, exactly like a struct — the pre-S1 refusal is gone.
			e.enumCopyDrop(ti)
			continue
		}
		e.structCopyDrop(ti)
	}
	for _, elem := range e.refnewElems {
		e.refnewHelper(elem)
	}
	// List element vtables + copy/drop definitions (after the struct helpers so a
	// list-of-struct's element thunk can call the struct's zg_copy_/zg_drop_).
	e.emitListHelpers()
	// Cleanup-stack drop thunks for every non-boxed non-POD Opt carrier (after the
	// struct/list/map helpers so an Opt-of-struct/list/map payload can call their
	// zg_drop_/zrt_list_drop/zrt_map_drop). A POD Opt carrier owns nothing, so it emits
	// no thunk and a value-only program stays byte-identical.
	e.emitOptDropHelpers()
	e.emitDeferHelpers()
	// Result/Either/optional force helpers (Phase 1f U0); emits nothing when the
	// program registered no carrier.
	e.emitResultHelpers()
}

// programHasRefLocal reports whether the program binds a bare Ref[T] to a name (a
// let binding, a by-value parameter, or a 'with' resource) — the only shape that
// registers the zg_ref_drop cleanup thunk. A struct-of-Ref uses its own drop-env
// thunk instead, so this stays false for a program that only nests Refs in structs.
func (e *emitter) programHasRefLocal() bool {
	// A boxed nullable-Opt local (`x: Node? = …`) is a bare `void*` cell (S1), so it uses
	// the same zg_ref_drop slot guard as a bare Ref local.
	isRef := func(t sema.Type) bool {
		if _, ok := t.(*types.Ref); ok {
			return true
		}
		return e.isBoxedOpt(t)
	}
	// A destructuring bind whose RHS tuple has a bare Ref leaf registers that leaf's slot
	// with the zg_ref_drop guard (registerDestructureDrops), so the thunk must exist even
	// though the binding's own type is the tuple, not a Ref. A struct-of-Ref leaf uses its
	// own drop-env thunk instead, so only bare Ref leaves reached through tuples count.
	var tupleHasBareRef func(t sema.Type) bool
	tupleHasBareRef = func(t sema.Type) bool {
		tup, ok := t.(*types.Tuple)
		if !ok {
			return false
		}
		for _, el := range tup.Elems {
			if isRef(el) || tupleHasBareRef(el) {
				return true
			}
		}
		return false
	}
	for _, t := range e.info.BindTypes {
		if isRef(t) || tupleHasBareRef(t) {
			return true
		}
	}
	for _, sig := range e.info.Funcs {
		for _, p := range sig.Params {
			if isRef(p) {
				return true
			}
		}
	}
	for _, inst := range e.prog.Funcs {
		found := false
		walkStmts(inst.Origin.Body, func(s ast.Stmt) {
			if w, ok := s.(*ast.WithStmt); ok && isRef(inst.ExprType(e.info, w.Resource)) {
				found = true
			}
			// A `for x in xs` over a list whose element bears a Ref copies each element
			// into a Ref-bearing loop var that registers the zg_ref_drop guard per
			// iteration (forInListBody), so the thunk must be emitted even when the program
			// binds no other bare Ref local.
			if f, ok := s.(*ast.ForStmt); ok && f.Iter != nil {
				if lt, ok := inst.ExprType(e.info, f.Iter).(*types.List); ok && e.containsRef(lt.Elem) {
					found = true
				}
			}
			// An if-let over a boxed nullable-Opt subject (`if n := node.next` with
			// `next: Node?`) evaluates the optional into a `void*` temp and registers it with
			// the zg_ref_drop slot guard (ifChain/registerDrop), even though the subject is
			// neither a bare-Ref local nor a boxed-Opt BINDING. So the thunk must be emitted
			// even when the program binds no other Ref local.
			if ifst, ok := s.(*ast.IfStmt); ok {
				for _, br := range ifst.Branches {
					if br.Bind != "" && e.isBoxedOpt(inst.ExprType(e.info, br.Cond)) {
						found = true
					}
				}
			}
		})
		if found {
			return true
		}
	}
	// The if-EXPRESSION binding-head form (`x := if n := node.next { … } else { … }`)
	// registers the same boxed-Opt slot guard. An IfExpr is an expression (walkStmts does
	// not descend into it), so scan the recorded expression types directly for one.
	for node := range e.info.ExprTypes {
		ie, ok := node.(*ast.IfExpr)
		if !ok {
			continue
		}
		for _, br := range ie.Branches {
			if br.Bind != "" && e.isBoxedOpt(e.info.ExprTypes[br.Cond]) {
				return true
			}
		}
	}
	return false
}

// tiContainsRef reports whether a specialized nominal type instance transitively
// holds a Ref (its fields/payloads are already concrete). A Boxed slot (S1) is a cell,
// so it makes its owner non-POD even when the payload nominal would itself be POD.
func (e *emitter) tiContainsRef(ti *mono.TypeInstance) bool {
	for _, f := range ti.Fields {
		if f.Boxed || e.containsRef(f.Type) {
			return true
		}
	}
	for _, v := range ti.Variants {
		for i, pt := range v.Payload {
			if v.Boxed[i] || e.containsRef(pt) {
				return true
			}
		}
	}
	return false
}

// slotCopy renders the retained/deep copy of one non-POD or boxed slot. A Boxed slot
// (S1) is a Ref cell regardless of its nominal payload type, so it retains directly;
// otherwise it defers to fieldCopy for the type's own copy arm.
func (e *emitter) slotCopy(t sema.Type, boxed bool, access string) string {
	if boxed {
		return fmt.Sprintf("zrt_ref_copy(%s)", access)
	}
	return e.fieldCopy(t, access)
}

// slotDrop renders the release/deep drop of one non-POD or boxed slot. A Boxed slot
// (S1) releases its cell directly; otherwise it defers to fieldDrop.
func (e *emitter) slotDrop(t sema.Type, boxed bool, access string) string {
	if boxed {
		return fmt.Sprintf("zrt_release(%s);", access)
	}
	return e.fieldDrop(t, access)
}

// enumCopyDrop emits a non-POD enum's copy and drop helpers (S1), removing the old
// Ref-in-enum refusal. copy shallow-copies the tagged union then, per variant, retains/
// deep-copies each boxed or non-POD payload slot; drop releases/deep-drops them in
// reverse slot order. A POD (or wholly boxed-free) variant is left to the shallow `r =
// x` copy and needs no teardown, so a fieldless/C-style enum never reaches here.
func (e *emitter) enumCopyDrop(ti *mono.TypeInstance) {
	name := ti.Mangled

	e.line(fmt.Sprintf("static %s zg_copy_%s(%s x) {", name, name, name))
	e.indent++
	e.line(fmt.Sprintf("%s r = x;", name))
	e.line("switch (x.tag) {")
	for _, v := range ti.Variants {
		if !e.variantNonPOD(v) {
			continue
		}
		e.line(fmt.Sprintf("case %d:", v.Tag))
		e.indent++
		for i, pt := range v.Payload {
			if !v.Boxed[i] && !e.containsRef(pt) {
				continue
			}
			acc := fmt.Sprintf("x.u.%s.f%d", v.Name, i)
			e.line(fmt.Sprintf("r.u.%s.f%d = %s;", v.Name, i, e.slotCopy(pt, v.Boxed[i], acc)))
		}
		e.line("break;")
		e.indent--
	}
	e.line("default: break;")
	e.line("}")
	e.line("return r;")
	e.indent--
	e.line("}")

	e.line(fmt.Sprintf("static void zg_drop_%s(%s *x) {", name, name))
	e.indent++
	e.line("switch (x->tag) {")
	for _, v := range ti.Variants {
		if !e.variantNonPOD(v) {
			continue
		}
		e.line(fmt.Sprintf("case %d:", v.Tag))
		e.indent++
		for i := len(v.Payload) - 1; i >= 0; i-- {
			if !v.Boxed[i] && !e.containsRef(v.Payload[i]) {
				continue
			}
			acc := fmt.Sprintf("x->u.%s.f%d", v.Name, i)
			e.line(e.slotDrop(v.Payload[i], v.Boxed[i], acc))
		}
		e.line("break;")
		e.indent--
	}
	e.line("default: break;")
	e.line("}")
	e.indent--
	e.line("}")

	e.line(fmt.Sprintf("static void zg_dropenv_%s(void *p) { zg_drop_%s((%s *)p); }", name, name, name))
	e.blank()
}

// variantNonPOD reports whether an enum variant carries any boxed or non-POD payload
// slot, so a wholly-POD variant emits no copy/drop arm.
func (e *emitter) variantNonPOD(v mono.VariantInst) bool {
	for i, pt := range v.Payload {
		if v.Boxed[i] || e.containsRef(pt) {
			return true
		}
	}
	return false
}

// structCopyDrop emits a non-POD struct's copy and drop helpers. copy shallow-copies
// the struct (POD fields and Ref pointers) then retains/deep-copies each non-POD
// field; drop releases/deep-drops each non-POD field in reverse declaration order.
func (e *emitter) structCopyDrop(ti *mono.TypeInstance) {
	name := ti.Mangled

	e.line(fmt.Sprintf("static %s zg_copy_%s(%s x) {", name, name, name))
	e.indent++
	e.line(fmt.Sprintf("%s r = x;", name))
	for _, f := range ti.Fields {
		if !f.Boxed && !e.containsRef(f.Type) {
			continue
		}
		e.line(fmt.Sprintf("r.zg_%s = %s;", f.Name, e.slotCopy(f.Type, f.Boxed, "x.zg_"+f.Name)))
	}
	e.line("return r;")
	e.indent--
	e.line("}")

	e.line(fmt.Sprintf("static void zg_drop_%s(%s *x) {", name, name))
	e.indent++
	for i := len(ti.Fields) - 1; i >= 0; i-- {
		f := ti.Fields[i]
		if !f.Boxed && !e.containsRef(f.Type) {
			continue
		}
		e.line(e.slotDrop(f.Type, f.Boxed, "x->zg_"+f.Name))
	}
	e.indent--
	e.line("}")

	// zg_dropenv_<T> adapts the typed deep-drop to the runtime cleanup stack's
	// void* thunk signature, so a struct local's teardown can be scheduled on scope
	// entry and run on every exit path (fallthrough, early return/break, abort).
	e.line(fmt.Sprintf("static void zg_dropenv_%s(void *p) { zg_drop_%s((%s *)p); }", name, name, name))
	e.blank()
}

// emitOptDropHelpers writes, for every non-boxed non-POD Opt carrier the program uses, a
// cleanup-stack drop thunk `zg_dropenv_<carrier>`: it reads the carrier through its slot
// and, when present, field-drops the payload. A non-POD Opt LOCAL schedules this thunk on
// the runtime cleanup stack (registerDrop), so its payload is released exactly once at
// scope exit. A POD Opt carrier owns nothing and emits no thunk (byte-identical).
func (e *emitter) emitOptDropHelpers() {
	for _, c := range e.orderedCarriers() {
		if c.kind != carrierOpt || !e.containsRef(c.left) {
			continue
		}
		e.line(fmt.Sprintf("static void zg_dropenv_%s(void *p) {", c.name))
		e.indent++
		e.line(fmt.Sprintf("%s *o = (%s *)p;", c.name, c.name))
		e.line(fmt.Sprintf("if (o->tag == 0) { %s }", e.fieldDrop(c.left, "o->"+c.okField())))
		e.indent--
		e.line("}")
		e.blank()
	}
}

// optDropEnvName is the cleanup-stack drop thunk for a non-boxed non-POD Opt local.
func (e *emitter) optDropEnvName(t sema.Type) string {
	c, _ := e.carrierFor(t)
	return "zg_dropenv_" + c.name
}

// fieldCopy renders the retained/deep copy of one non-POD field access.
func (e *emitter) fieldCopy(t sema.Type, access string) string {
	// a managed str field/element/value retains its cell (S2).
	if t != nil && t.Kind() == types.KStr {
		return fmt.Sprintf("zrt_str_retain(%s)", access)
	}
	// a boxed nullable Opt field (`Node?`) IS a Ref cell (S1): retain it (NULL-tolerant).
	if e.isBoxedOpt(t) {
		return fmt.Sprintf("zrt_ref_copy(%s)", access)
	}
	switch ct := t.(type) {
	case *types.Ref:
		return fmt.Sprintf("zrt_ref_copy(%s)", access)
	case *types.List:
		// a list field / element deep-copies through its instance's value copy helper.
		return fmt.Sprintf("%s(%s)", e.listCopyFn(t), access)
	case *types.Chan:
		// a channel field/element retains the handle, and — like the value copy above — a
		// SEND-capable one also bumps the sender count, because the sender count is what
		// closes the channel. Copying a struct that holds one is copying the handle: a
		// `testing.Context` passed by value shares the one channel it carries, and the copy
		// has to be a holder in its own right or the original's scope exit closes a channel
		// the copy is still sending on.
		if ct.Dir == types.ChanRecv {
			return fmt.Sprintf("zrt_chan_copy(%s)", access)
		}
		return fmt.Sprintf("zrt_chan_sender_copy(%s)", access)
	case *types.Struct:
		return fmt.Sprintf("%s(%s)", e.copyHelperName(t), access)
	case *types.Enum:
		// a recursive/non-POD enum field deep-copies through its generated helper (S1).
		return fmt.Sprintf("%s(%s)", e.copyHelperName(t), access)
	case *types.Opt:
		// a non-boxed non-POD Opt field/element/value: copy the carrier by value and, when
		// present, retain/deep-copy its payload (boxed and POD Opts never reach here).
		return e.optFieldCopy(t, access)
	}
	e.unsupportedRef(nil, t)
	return access
}

// optFieldCopy renders the retained/deep copy of a non-boxed non-POD Opt carrier: the
// carrier is copied by value, and when it is present (tag 0) its payload is field-copied
// (retained/deep-copied) so both holders own it; an absent carrier carries as-is. A POD
// Opt never reaches here (its containsRef is false, so it copies with a bare `=`).
func (e *emitter) optFieldCopy(t sema.Type, access string) string {
	c, ok := e.carrierFor(t)
	if !ok {
		e.unsupportedRef(nil, t)
		return access
	}
	// optFieldCopy runs both during helper emission (structCopyDrop, before any function
	// body, when e.used is nil) and inside a function body, so the temp name is minted from
	// the always-present counter rather than freshName (which writes the nil e.used map).
	e.counter++
	tmp := fmt.Sprintf("zg_optc__%d", e.counter)
	slot := tmp + "." + c.okField()
	return fmt.Sprintf("({ %s %s = %s; if (%s.tag == 0) { %s = %s; } %s; })",
		c.name, tmp, access, tmp, slot, e.fieldCopy(t.(*types.Opt).Elem, slot), tmp)
}

// optFieldDrop renders the release/deep drop of a non-boxed non-POD Opt carrier: when it
// is present (tag 0) its payload is field-dropped; an absent carrier owns nothing. A POD
// Opt never reaches here.
func (e *emitter) optFieldDrop(t sema.Type, access string) string {
	c, ok := e.carrierFor(t)
	if !ok {
		e.unsupportedRef(nil, t)
		return ";"
	}
	slot := fmt.Sprintf("(%s).%s", access, c.okField())
	return fmt.Sprintf("if ((%s).tag == 0) { %s }", access, e.fieldDrop(t.(*types.Opt).Elem, slot))
}

// fieldDrop renders the release/deep drop of one non-POD field access.
func (e *emitter) fieldDrop(t sema.Type, access string) string {
	// a managed str field/element/value releases its cell (S2).
	if t != nil && t.Kind() == types.KStr {
		return fmt.Sprintf("zrt_str_release(%s);", access)
	}
	// a boxed nullable Opt field (`Node?`) IS a Ref cell (S1): release it (NULL-tolerant).
	if e.isBoxedOpt(t) {
		return fmt.Sprintf("zrt_release(%s);", access)
	}
	switch ct := t.(type) {
	case *types.Fn:
		// a function-value field/element releases its refcounted environment box (managed).
		return fmt.Sprintf("zrt_release((%s).env);", access)
	case *types.Ref:
		return fmt.Sprintf("zrt_release(%s);", access)
	case *types.List:
		return fmt.Sprintf("zrt_list_drop(&(%s));", access)
	case *types.Map:
		return fmt.Sprintf("zrt_map_drop(&(%s));", access)
	case *types.Chan:
		// the mirror of the fieldCopy case: a receive-only handle releases the refcount, a
		// send-capable one releases the sender count too — and THAT release is what closes
		// the channel, so a struct holding a send-capable handle ends the stream when its
		// last copy goes. Dropping the struct is the whole of that event.
		if ct.Dir == types.ChanRecv {
			return fmt.Sprintf("zrt_chan_release(%s);", access)
		}
		return fmt.Sprintf("zrt_chan_sender_release(%s);", access)
	case *types.Struct:
		return fmt.Sprintf("%s(&%s);", e.dropHelperName(t), access)
	case *types.Enum:
		// a recursive/non-POD enum field deep-drops through its generated helper (S1).
		return fmt.Sprintf("%s(&%s);", e.dropHelperName(t), access)
	case *types.Opt:
		// a non-boxed non-POD Opt field/element/value: release its payload only when present.
		return e.optFieldDrop(t, access)
	}
	e.unsupportedRef(nil, t)
	return ";"
}

// refnewHelper emits a Ref allocation helper for a payload type: it allocates the
// box (with the payload's drop thunk, or NULL for a POD payload), stores the value,
// and returns the box pointer. A single expression, so a construction site is one
// call — and it exercises zrt_ref_alloc / zrt_ref_payload exactly as the design
// specifies the payload is reached.
func (e *emitter) refnewHelper(elem sema.Type) {
	ct := e.ctype(elem)
	idx := e.refnewIdx[elem.String()]
	// A non-POD nominal payload (a struct or a recursive/non-POD enum, S1) needs a thunk
	// adapting its typed deep-drop to the runtime's void* cell-drop signature.
	if e.nominalHasDrop(elem) {
		e.line(fmt.Sprintf("static void zg_refdrop_%d(void *p) { %s((%s*)p); }", idx, e.dropHelperName(elem), ct))
	}
	e.line(fmt.Sprintf("static void *zg_refnew_%d(%s v) {", idx, ct))
	e.indent++
	e.line(fmt.Sprintf("void *r = zrt_ref_alloc(sizeof(%s), %s);", ct, e.refDropFn(elem)))
	e.line(fmt.Sprintf("*(%s*)zrt_ref_payload(r) = v;", ct))
	e.line("return r;")
	e.indent--
	e.line("}")
	e.blank()
}

// refDropFn is the zrt_drop_fn a Ref carries for a payload type: NULL for a POD
// payload (nothing to tear down), else a thunk that adapts the payload's typed drop
// helper to the runtime's void* signature. A payload that itself holds a Ref but is
// not a supported struct shape is reported (see unsupportedRef).
func (e *emitter) refDropFn(elem sema.Type) string {
	if !e.containsRef(elem) {
		return "NULL"
	}
	if e.nominalHasDrop(elem) {
		return "&" + e.refThunkName(elem)
	}
	e.unsupportedRef(nil, elem)
	return "NULL"
}

// nominalHasDrop reports whether a boxed payload is a nominal struct/enum with a
// generated deep-drop helper (zg_drop_<T>) — the payloads S1 boxes. A bare Ref/list/map
// payload is handled by its own arm, not a nominal drop thunk.
func (e *emitter) nominalHasDrop(elem sema.Type) bool {
	switch elem.(type) {
	case *types.Struct, *types.Enum:
		return e.containsRef(elem)
	}
	return false
}

func (e *emitter) refThunkName(elem sema.Type) string {
	return fmt.Sprintf("zg_refdrop_%d", e.refnewIdx[elem.String()])
}
