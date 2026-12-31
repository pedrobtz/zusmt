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

CaDiCaL's side of the proof is closed before any of that, in the child as
in the owner (#98). Releasing the solver writes to the proof: it traces the
deletion of garbage binary clauses it deferred, and skips that only once its
own `File` is closed, which writes nothing since CaDiCaL does not own the
`FILE`. The fork guard as first written closed the `FILE` and then released
the solver, so the release wrote to a stream already closed, which glibc has
freed.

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

That holds when no solve runs too (#105, 31 December 2026). With
`limit = 0`, or an interrupt before the first solve, the limits used to stay
pending, in the handle and in CaDiCaL, and bounded the caller's next solve.
`sat_solutions()` now takes them off the solver before its first solve
(`zusat_limits_take()`, which resets CaDiCaL's limits to the values its own
`reset_limits()` uses) and hands them to each solve itself. Documenting the
exception instead was the other option the issue offered; consuming them
keeps the one rule the help page and this section state.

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

## A SAT solver after CaDiCaL refuses a call

Settled on 31 December 2026 by #99.

CaDiCaL checks its contracts as it goes, and a refusal reaches R as an error
raised from inside it, which longjmps out of the call. Some of what the call
did is then left behind: `ccadical_add()` checks each literal as it arrives,
so the literals before the refused one stay in CaDiCaL's open clause, and
the next clause added continues it. A solver in that state answers a
different formula from the one the caller built.

Checking every rule before the first literal is not possible from outside
CaDiCaL (whether a variable is an extension variable is internal to it), so
the handle records instead that a call is in progress. Every call into
CaDiCaL that can change its state sets a flag in the handle before and
clears it after; a flag still set means the last such call was abandoned.
Every later use of that handle is refused with class `zusmt_sat_unusable`,
and `print()` says so. The finalizer still closes the proof file and
releases the solver. The package's own checks, and its own errors, come
before the flag is set or after it is cleared, so only a refusal from
CaDiCaL leaves it set. A solve stopped by an interrupt is not one: the
terminator returns normally and the error is raised after the flag is
cleared.

No option the package accepts makes CaDiCaL refuse a literal the package's
own checks accept: the three that did are refused by `sat_option()` (#102).
So the flag is a backstop, reached through those options set below
`sat_option()`, which is how the tests reach it.

## CaDiCaL options that do not fit the API

Settled on 31 December 2026 by #102. The issue offered supporting `factor`
or refusing it; this is the conservative call.

`sat_option()` refuses to set `factor`, `factorcheck` and `checkfrozen`,
with class `zusmt_sat_unsupported_option`, and reading them is allowed. A
sweep of every option at both bounds found only these three misbehaving.
`factor` (bounded variable addition) adds extension variables above the
user's. CaDiCaL counts them in `ccadical_vars()`, which is what
`sat_n_vars()`, the default `vars` and every model read walk, and it refuses
any literal over them or over a variable not declared first. The package
numbers variables implicitly, by the literals it sees, and allocates
cardinality auxiliaries above the highest so far, so supporting `factor`
would mean declaring every variable before use and reporting user
variables separately from CaDiCaL's count. `factorcheck = 2` and
`checkfrozen` make CaDiCaL refuse literals the same way, and a literal
refused part-way through a clause leaves the solver unusable (#99).

The refusal is in R. The C entry point still sets them, so the tests can
reach the state #99's guard protects against.

## LRAT proofs numbered as the CNF

Settled on 31 December 2026 by #97.

An LRAT checker numbers the CNF's clauses 1 to m in file order, and each
proof step names its antecedents by those numbers. CaDiCaL numbers original
and derived clauses from one counter. Its DIMACS parser reserves the first
m ids before anything is derived, but through the API each clause takes the
next id as it is added, so an original clause added after a derived one (a
unit that simplified an earlier clause, a solve, a blocking clause from
`sat_solutions()`) gets an id that is not its position. Such a proof is
sound, but no checker accepts it against the CNF `write_dimacs()` writes.

So zusmt renumbers. For LRAT, CaDiCaL writes to a scratch file in the
session's temporary directory, and a proof tracer of the package's own
(`src/zusat_proof.cpp`) records the id each original clause got. Closing
the proof, by `sat_close_proof()` or the finalizer, rewrites the scratch
file into the user's: the k-th original clause becomes k, and a derived
clause with id d becomes m + d, which keeps derived ids increasing and
above m. Hints and deletions are mapped the same way, text and binary
alike. One more fix comes with it: an incremental add can bring back a
clause CaDiCaL had eliminated, under its old id, after the LRAT file had
deleted it, so deletions of any clause restored later are dropped.
Deleting is never needed for a proof to check.

The tracer needs the C++ `Solver`, which the C API keeps inside a wrapper
defined only in `ccadical.cpp`. A rule in `tools/patches/cadical.sh` appends
one accessor to that file, `zusat_ccadical_solver()`, and changes nothing
else. That was preferred to copying the wrapper's layout into our own code,
which would break silently on a bump, and to replacing the C API with a shim
of our own.

FRAT is left as CaDiCaL writes it, since it names every original clause as
it is added. VeriPB is refused with class `zusmt_sat_unsupported_proof`:
it numbers constraints by position too, and CaDiCaL writes its header line
only from its DIMACS parser, so through the API no VeriPB checker loads it.

The oracle is an LRAT checker in R (`tests/testthat/helper-sat-lrat.R`),
independent of CaDiCaL and of the renumbering, that checks every step hint
by hint against `write_dimacs()` numbering; `lrat-check` from the drat-trim
repository runs too when it is on the PATH.

## A batch add under an interrupt

Settled on 31 December 2026 by #103.

R raises an interrupt, and a `setTimeLimit()` error, only between
evaluations, never inside a `.Call`. So a batch is atomic if it is one
`.Call`: `add_clauses()` passes the whole list to `zusat_add_clauses()`,
which checks every clause first and then adds them all. A cardinality
encoding passes its auxiliary range in the same call, and the C side binds
it in the solver's R environment once the clauses are in. `sat_solver()`
creates that binding, so rebinding it allocates nothing and cannot fail
between the clauses and the range.

The documented terminal state is the batch whole or not at all, with the
solver usable either way. The issue's other option, recording the range
first and rolling back on an error, was not taken: CaDiCaL cannot remove an
original clause, so there would be nothing to roll back to. A batch of
millions of clauses is not interruptible while it is added, which is the
price; each clause costs a few CaDiCaL calls, so it is seconds at most.

## An enumeration under an interrupt

Settled on 31 December 2026 by #104.

`sat_solutions()` blocks each model in the solver as it finds it, and a
blocking clause cannot be taken back. The issue offered blocking under an
activation literal dropped on exit instead, which would make blocking
temporary, against what the help page promises for a solver, and would put
an extra variable into every enumeration. So the conservative call is the
other one: the models leave with the error. An interrupt is turned into an
error of class `zusmt_sat_interrupted`, and any error, a `setTimeLimit()`
included, gets the models found so far as its `solutions`, a
`zusmt_sat_solutions` with `complete` `FALSE` and `stopped`
`"interrupted"`. That is the documented terminal state: every model the
solver has blocked is in `solutions`, the last one possibly not yet blocked,
and the solver stays usable, so a second enumeration finds exactly the rest.
`sat_solve()` and `sat_simplify()` raise the same class when interrupted
inside CaDiCaL.

The enumeration's `constraint` and limits now go in the solve's own
`.Call`, rather than being set by one call and consumed by the next, so an
interrupt between the two can no longer leave the constraint pending for
the caller's next solve.

## Where a SAT interrupt lands, and how the tests land one

Settled on 31 December 2026 by #80, in the release pull request.

An interrupt reaches the SAT half at three kinds of site: between R
evaluations, at the entry of `zusat_add_clauses()` and `zusat_solve()`,
and at each poll of CaDiCaL's terminator in a solve or a simplify. The
entries call `R_CheckUserInterrupt()` after their checks and before their
first change, where no resource is held, so an interrupt already pending
stops the call before anything is added rather than surfacing after it all
is. That is the "none" side of #103 and the place an interrupt between an
enumeration's model and its blocking clause lands (#104).

The entry and terminator sites share a test hook,
`zusat_arm_test_interrupt(n)`: the n-th site from the call fires as a user
interrupt there would, an entry by signalling R's `interrupt` condition
(through `signal_test_interrupt()`), a poll by making the terminator report
one. It returns the number of sites passed since the previous call, so a
test counts an operation's sites and then lands an interrupt at each in
turn. `tests/testthat/test-sat-interrupt.R` does that for a batch, a
cardinality encoding, an enumeration with and without a constraint, a solve
and a simplify, and checks the terminal state each time. It replaced sweeps
of `setTimeLimit()` values, which landed only where a build happened to
check for an interrupt: on Windows none of 80 limits landed, and under the
sanitizers a limit expiring inside a `.Call` landed in the test helper
itself. The hook is a countdown in static storage that nothing arms outside
the tests; a disarmed site costs an increment and a comparison.

## Corrupt and compressed DIMACS input

Settled on 31 December 2026 by #100. The issue left the choice open, so this
one is the implementer's call.

`read_dimacs()` reads the file as bytes. It refuses a NUL byte anywhere,
comments included, because no DIMACS text has one and `readLines()` used to
end a line at it.

Compressed files stay readable. `file()` decompressed gzip, bzip2, xz and
zstd without the documentation saying so, and benchmark sets ship `.cnf.xz`,
so refusing them would break working code. What changes is that the stream
must decode completely. R has no one reader that checks every format, so each
format uses one that does, and a warning while decoding is an error:

- bzip2 and zstd: `memDecompress()`, which reports their truncation and CRC
  errors.
- xz: the `xzfile()` connection, which warns where `memDecompress()` returns
  a truncated stream in part.
- gzip: the `gzfile()` connection, then the file's trailer. The connection
  checks a member's CRC only if it reaches the member's end, so a stream cut
  short, or damaged so that it never ends, decodes in part with no warning.
  The trailer holds the CRC-32 and the length of the content. R's only CRC-32
  is the one `gzfile()` writes, so the decoded bytes are compressed again at
  level 1 and the two trailers compared. `memDecompress()` is not used for
  gzip at all. Built with libdeflate, it sizes its buffer from the trailer,
  so a trailer claiming 4 GiB asks for 4 GiB, and on some damaged streams it
  retried for over four minutes before failing.

A gzip or bzip2 file with anything after its first stream is refused. That
covers concatenated members (`cat a.gz b.gz`, pbzip2's output) as well as
trailing garbage. For bzip2, `memDecompress()` ignores what follows the
first stream, and the connection that reads every stream checks none of
them, so the two readers' output must agree. For gzip, the trailer is the
last member's alone, so it does not match the whole content. Users
decompress such files first.

The leniency the documentation promises is unchanged. A header that disagrees
with the body and a final clause without its `0` are still read, because
files in the wild do both. So a plain-text file cut short mid-clause still
reads as the clauses before the cut. Only a compressed stream carries the
checksum that tells a cut from an author's choice.

## DIMACS is bytes

Settled on 31 December 2026 by #106.

`read_dimacs()` never decodes the file. Every pattern runs with
`useBytes = TRUE` and spells its classes out in ASCII, because `[[:space:]]`
and `[0-9]` follow the session's locale. Comments are skipped unread, so
their encoding does not matter. Outside them, a non-ASCII byte is part of a
token and the token is refused: a no-break space does not separate literals,
and a fullwidth digit is not one, in any locale. An error message shows a bad
token's bytes outside printable ASCII as `\xNN`, so the message is the same
everywhere too.

A UTF-8 byte order mark at the very start of the file is skipped. It is the
one non-ASCII sequence an editor adds to a text file unasked, and it was
already read in a UTF-8 session, so skipping it everywhere breaks nothing. A
BOM anywhere else is refused as part of a token.

`write_dimacs()` is held to the same rule from the other side. It writes
comments in UTF-8 whatever the session, through a binary connection, so the
file is identical on every platform and in every locale.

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
which is what a print method should do with a handle it cannot read. A
solver CaDiCaL left unusable (#99) prints the same one line, with
"CaDiCaL refused a call part-way through" as the reason in place of the
error's longer message.
