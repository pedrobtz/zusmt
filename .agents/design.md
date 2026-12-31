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
