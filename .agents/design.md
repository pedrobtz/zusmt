# zusmt design decisions

The package's design so far lives in [roadmap.md](../roadmap.md) (each
stage's decisions) and [CLAUDE.md](../CLAUDE.md) (the invariants). This file
records decisions taken since, one section each, with the date and the issue
that settled it.

## Deep input and the C stack

Decided 2026-12-30, in #93 (the maintainer approved the expert's option (b)).

**The decision.** The solver takes 10,000 levels of nesting, or fewer where
the C stack is small. Past that, the call raises `zusmt_input_too_deep` and the
solver stays usable. Two mechanisms, each for a different part:

- `kMaxNesting` (10,000, `src/solver.cc`) stays. It is the promise to users
  and a cheap refusal before anything is parsed, and it is exact: 10,000
  runs and 10,001 is refused.
- A stack guard keeps the C stack safe. `zusmt::StackGuard`
  (`src/r_compat.h`) is armed at each SMT `.Call` entry with
  `stack_budget()`, from `Cstack_info()`. Patch rule 18 has the five
  recursive functions in the vendored solver call `zusmt::check_stack()`
  first: `parseTerm`, `sortFromASTNode`, `Logic::printTerm_`, `Logic::pp`
  and `ConfValue(const ASTNode&)`. Once the stack used since arming passes
  the budget less a 256 KB reserve, the check throws the classed error,
  which unwinds through upstream's destructors to the boundary. Patch rule
  19 makes `~ASTNode` iterative, since a destructor may neither overflow
  nor throw.

**Why not a fixed count.** A level costs about 128 bytes in `parseTerm` at
`-O2`, about 500 bytes in `printTerm_`, and 3.3–4.2 KB under gcc ASan with
LTO. Stacks run from 512 KB to 64 MB. So the safe depth varies about 4,000-fold
between builds, and a count tuned to one build drifts with the next: the
CaDiCaL 3.1.1 bump moved gcc-asan's edge from 7,500 to 5,000 levels without
touching OpenSMT. A count also misses terms that are deep without deep text:
a 20,000-long chain of `define-fun`s, each three levels deep, crashed
`smt_unsat_core()` on a plain build with an 8 MB stack.

**Details that are easy to get wrong.**

- The budget comes from R's `Cstack_info()`, which is API. `R_CStackLimit`,
  `R_CStackStart` and `R_CStackDir` are not, in R 4.6. Where `Cstack_info()`
  gives `NA` (R embedded, or an unlimited stack), the guard asks the
  operating system for the thread's stack (`src/stack_os.cc`), and failing
  that assumes 1 MB.
- The check compares `__builtin_frame_address(0)`, not the address of a
  local, because ASan can move locals to a heap-allocated fake stack.
- The vendored solver catches only `ApiException` and `std::logic_error`
  (and `MainSolver` one `std::overflow_error`), so the guard's
  `condition_error` reaches the firewall. `C_solver_interpolant()`, which
  reclassifies upstream's exceptions as `zusmt_unsupported_input`, passes a
  `condition_error` through unchanged.
- No caller of `printTerm` or `pp` is a destructor or `noexcept`, so the
  throw cannot reach `std::terminate` that way (checked 2026-12-30 over the
  vendored tree and `src/`).
- `ConfValue`'s copy constructor, assignment, destructor and `toString()`
  recurse too, unguarded. Each has a smaller frame than the guarded
  constructor (72, 88, 56 and 120 bytes against 152 under clang ASan), so a
  value the constructor could build, they can walk.
- The iterative destructor allocates its work list, so running out of
  memory while freeing a tree calls `std::terminate`.
- The recursion sites must be re-audited at each OpenSMT bump. A new
  recursive function needs a line in rule 18.

## A tracing SAT solver in a forked process

Settled on 30 December 2026 by #60.

A proof file belongs to the process that called `sat_trace_proof()`. The
handle records that process's id. In any other process, which on Unix means
a fork, every call that could write a proof step or close the file is an
error: `sat_add()`, `sat_solve()`, `sat_simplify()`, `sat_constrain()`,
`sat_reserve()` when it declares variables, `sat_conclude()` and
`sat_close_proof()`. The finalizer gives the child's copy of the stream up
without writing it: it points the descriptor at `/dev/null`, then closes the
`FILE`, so neither `fclose` nor an `exit()` that flushes every stream can
write the parent's buffered steps a second time. If `/dev/null` cannot be
opened, the stream is left open and unflushed, a leak in the child rather
than a corrupt proof.

This is the owner guard the sibling packages use: mdbx and zuhttp also
abandon, and refuse to use, what a foreign process inherited. Refusing
in the child, rather than letting it solve without a proof, keeps the
contract of `sat_trace_proof()`: every step of a traced solver is in the
proof. A solver that is not tracing owns no OS resource, so it works in a
child as before; the SMT handle owns none either, so it needs no guard.
Windows has no `fork()`, and there every process is the owner.

## A timeout beyond the clock

Settled on 30 December 2026 by #61.

`smt_check()` measures its `timeout` on `std::chrono::steady_clock`, whose
range ends about 9.22e9 seconds (292 years) from its epoch. A finite
timeout that does not fit in what is left of that range, less a second of
margin, sets no deadline, as `Inf` does. It is not an error: the caller
asked for a bound no solve can reach, and an error would break code that
passes a large number to mean "no limit". The R side's validation
(positive, not NA) is unchanged.

## Limits across an enumeration

Settled on 30 December 2026 by #63. The issue left the choice open, so this
one is the implementer's call, made from what the documentation promised.

`sat_limit()` sets a limit for the next solve, and `sat_solutions()` solves
once per model. The limits pending when `sat_solutions()` is called now
bound each of its solves, each with the full budget, not the enumeration
as a whole. The handle records each limit as it is set, and
`sat_solutions()` applies them again before every solve. A solve that
reaches a limit ends the enumeration with `stopped = "unknown"` and
`complete = FALSE`, as an `"unknown"` does already. The limits are consumed
by the enumeration, so the next `sat_solve()` is unbounded.

Per solve, because the documentation says limits last one solve and
CaDiCaL's limits are themselves per solve. A total budget would need zusmt
to charge each solve's work against it, and a limit would then mean one
thing to `sat_solve()` and another to `sat_solutions()`. Refusing a limit
before an enumeration, as a pending constraint is refused, would break code
that sets one today.

## A SAT solver restored from a file

Settled on 31 December 2026 by #114.

Serializing a SAT solver keeps its class and drops its address, so
`readRDS()`, `load()` and `unserialize()` give a handle to nothing. Every
call on one is refused in C by `handle_from()` ("solver handle is no longer
valid"), and that is the right answer: there is no solver to restore.
`print()` reads both of its counts before writing anything, and when that
fails it prints one line naming the error. It does this in R, with no new C
entry point such as the SMT half's `C_solver_is_live()`, because the C
error already says what is wrong and a second check in C would only restate
it. The cost is that `print()` reports any error from the counts this way,
which is what a print method should do with a handle it cannot read.
