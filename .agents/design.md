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
  `stack_budget()`, from `Cstack_info()`. Patch rule 18 has four
  recursive functions in the vendored solver call `zusmt::check_stack()`
  first: `parseTerm`, `sortFromASTNode`, `Logic::printTerm_` and
  `Logic::pp` (rule 26 adds the other printers; #96, below). Once the
  stack used since arming passes the budget less a 256 KB reserve, the
  check throws the classed error, which unwinds through upstream's
  destructors to the boundary. Patch rule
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
  that assumes 1 MB (`kStackFallback`, #112): Windows' default main-thread
  stack and the smallest of the platforms built for. The figure must not
  exceed the real stack, since too small only refuses deep input early.
  The arithmetic is `detail::usable_stack()`, tested through the
  `stack_usable()` hook at, below and above the reserve.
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
  recursed too, unguarded, on the claim that each had a smaller frame than
  the guarded constructor. That was measured under clang ASan only, and it
  is false at `-O2`: `toString()` takes about 356 bytes a level, so a value
  2,799 deep was accepted and crashed `(get-option)` under 1 MB (#96). All
  five are iterative now (rule 22), and the constructor is no longer
  guarded.
- The iterative destructor allocates its work list, so running out of
  memory while freeing a tree calls `std::terminate`.
- The recursion sites must be re-audited at each OpenSMT bump. A new
  recursive function needs a line in rule 18 or 26, or a rule of its own.

## The rest of the recursion deep input reaches

Decided 2026-12-31, in #96.

**The audit.** Rule 18 guarded the functions #93 found by reading. #96
found two more by running, so this one took the call graph instead: every
vendored source compiled to LLVM IR at `-O0` and `-O1` (tail calls survive
only the first), its recursive cycles listed, and each cycle whose depth
follows the input driven with deep input under 512 KB to 8 MB stacks.
Recursion through virtual calls was checked by name, since the IR cannot
see it; every such call delegates to another object. What the input
reaches:

- In `smt_check()`: `Egraph::declareTermRecursively` (crashed),
  the array solver's weak-equivalence walks, the explainer's path
  compression and the Tseitin readers of nested `or` and `and`.
- In `(get-value)`: `Model::evaluate` (crashed) and the printer of the
  term's syntax tree.
- In `(set-option)`, `(set-info)` and their getters: `ConfValue`'s five
  walks (`toString()` crashed).
- In printing and interpolation: `SStore::printSort`, the interpolant
  simplifications behind `:simplify-interpolants`, and the UF
  interpolator's walks over the congruence graph.

Left alone, each bounded: `Tableau::normalizeRow` and `ArithLogic::mkNeg`
(sums are flat, so they recurse at most once), `ASTNode::print` (nothing
calls it), and the sorts, `std::map` destructors and introsorts, which
recurse by the logarithm of a size.

**Iterative where a check runs, guarded where it prints.** Rules 20 to 25
replace each function the check or an option value reaches with a work
list that visits in the same order. A throw from the middle of
`smt_check()` could leave the solver half updated, and the answers after
it wrong; a loop has no such case, and decides input of any depth.
Printing and interpolating build nothing the solver keeps, so rule 26
gives those `zusmt::check_stack()`, as rule 18 does, and they refuse with
`zusmt_input_too_deep`. Each replaced function is compared whole before it
is replaced (`replace_block` in `tools/patches/opensmt.sh`), so an upstream
change to one fails the re-vendor.

**What is not tested.** Upstream's array solver takes 45 seconds on a
chain of 6,000 stores, so no test reaches the depth where its walks
overflowed before `declareTermRecursively` did; and preprocessing
flattened every nested `or` and `and` tried before the Tseitin readers
saw it. Both are fixed because nothing else bounds them. The tests that
do reproduce a crash (`test-deep-input.R`) run a child `Rscript` under
`ulimit -s 1024`, because the failure ends the process.

## Strings in the nesting count

Decided 2026-12-31, in #101. The issue left the choice open; this is the
conservative one.

`check_nesting()` follows the vendored lexer, not SMT-LIB 2.6, because the
lexer decides what the parser sees as structure. In a string the lexer
takes `\"` as an escaped quote and `\\` as an escaped backslash, which 2.6
does not; a doubled `""` ends one string and starts the next, which leaves
the parentheses counted exactly as 2.6's escaped quote would. Making the
lexer follow 2.6 instead would change what `"say \"hi\""` means to every
script that relies on it today, so the lexer keeps its escapes.

A backslash before anything else had no lexer rule at all: flex's default
rule wrote it to `yyout`, which patch rule 5 leaves `NULL`, and R
crashed. Patch rule 27 makes the lexer keep it in the string, which is what
2.6 says a backslash is, and the count reads it the same way. Nothing could
have relied on the old behaviour.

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

## No subprocess code in CaDiCaL

Settled on 31 December 2026 by #107, which the issue's requested change left
open in one place: with `ZUSAT_NO_PIPES` gone (it guarded a `#ifndef _WIN32`
that rel-3.1.1 does not have), `File::read_pipe` still `popen()`s a
decompressor, so the built object links `popen` and `pclose`.

`tools/patches/cadical.sh` now makes `read_pipe` return `0` instead of
calling `popen`, and `File::close` call `fclose` where it called `pclose`.
`File::read` already falls back to opening the path itself when `read_pipe`
fails, so a `.gz` path is read as a plain file, and `close_input` is never
2, so the `fclose` is unreachable. The package never gives CaDiCaL a path
(clauses arrive through the API, and `read_dimacs()` parses in R), so no
behaviour a user can reach changes. The alternative, keeping the call and
only asserting in CI that it is there, would have shipped code that can run
a shell command for no use.

Every rule in the script goes through `rule`, which counts the matches and
fails unless the count is the one expected, and the closing guard greps the
patched tree for `popen`, `pclose`, `fork`, `exec*` and `system` calls.
`tests/testthat/test-abi.R` checks the built object itself with `nm`,
because a rule that matches can still leave a call behind through a header.
The include the script prepends to a patched file is written with `cat`, not
command substitution, which had stripped each file's final newline; that
also removes the `citten.c` rule, which only repaired the damage.

The object's `popen` and `pclose` on macOS were OpenSMT's, not CaDiCaL's
alone: `common/SystemQueries.h` runs `ps` through `popen()` in `memUsed()` on
macOS and FreeBSD, for the "Memory used" lines of proof transformation at
verbosity 2. Linux reads `/proc` and Windows has a stub returning 0. Section 6
of `tools/patches/opensmt.sh` deletes that branch, so those platforms take the
stub, and the script's closing guard fails on a `popen` or `fork` call in the
tree. Only a debugging figure changes, on a code path no R function turns on.
