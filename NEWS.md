# zusmt 0.2.0

zusmt now solves Boolean satisfiability problems as well as SMT ones: the
`zusat` package has joined it. `zusat` users install zusmt instead; the
changes below that concern the `sat_*` functions are relative to `zusat`
0.1.0.

## Breaking changes

* The SAT classes are renamed for their new home: `zusat_solver`,
  `zusat_solution` and `zusat_solutions` are now `zusmt_sat_solver`,
  `zusmt_sat_solution` and `zusmt_sat_solutions`, with their methods and
  help topics. Code that tested `inherits(x, "zusat_solution")` needs the
  new name; the functions themselves are unchanged.
* `read_dimacs()` refuses input it used to misread (#100). A NUL byte ended
  its line, so `1 <NUL> 0` lost its `0` and joined the next clause, and a
  truncated gzip file read as the clauses before the cut. A NUL byte is now
  an error, a file compressed with gzip, bzip2, xz or zstd must decode
  completely, and a second gzip or bzip2 stream, or anything after the
  first, is refused. Every `read_dimacs()` error now has class
  `zusmt_dimacs_error`, under `zusmt_error`, with a more specific class
  first.
* `sat_option()` refuses to set CaDiCaL's `factor`, `factorcheck` and
  `checkfrozen` options, with an error of class
  `zusmt_sat_unsupported_option`; reading them still works (#102). Under
  `factor`, CaDiCaL adds variables of its own, which `sat_n_vars()` counted
  as the caller's, so `sat_solve()`, `sat_value()` and `sat_solutions()`
  aborted, and all three options make CaDiCaL refuse literals zusmt accepts.
* `sat_trace_proof(format = "veripb")` is refused, with an error of class
  `zusmt_sat_unsupported_proof` (#97). Through the API, CaDiCaL numbers a
  VeriPB proof's constraints differently from the CNF and writes no header
  line, so no VeriPB checker could load one.
* An interrupt during `sat_solutions()`, `sat_solve()` or `sat_simplify()` is
  now an error of class `zusmt_sat_interrupted`, under `zusmt_error`, rather
  than R's interrupt condition (#104). An interrupted `sat_solutions()` lost
  the models it had found, though it had already blocked them in the
  solver, so enumerating again missed them and reported itself complete.
  Now any error that stops an enumeration, a `setTimeLimit()` included,
  carries the models found so far as its `solutions`, a
  `zusmt_sat_solutions` marked incomplete, and a second enumeration finds
  exactly the rest. A `constraint` given to the enumeration is no longer
  left pending on the solver.

## New features

* SAT solving, with a bundled copy of the CaDiCaL solver, 3.1.1 (#54): the
  `sat_*` functions, `read_dimacs()` and `write_dimacs()` of `zusat`. The
  two APIs are separate: a SAT solver handle is refused by the `smt_*`
  functions and an SMT one by the `sat_*` functions.
* `sat_solve()` solves a formula or an incremental solver, returning a
  type-stable data frame of variable assignments.
* `sat_solutions()` enumerates models, with `vars` to project onto the
  variables that matter.
* `read_dimacs()` and `write_dimacs()` for the format every solver and
  benchmark set speaks.
* `sat_limit()` bounds how hard a solve may work, so a solve can return
  `"unknown"` rather than running indefinitely.
* `sat_constrain()` adds a clause for one solve only; `sat_fixed()` reports
  literals proved at the root; `sat_simplify()` runs inprocessing alone.
* `sat_at_most()`, `sat_at_least()` and `sat_exactly()` encode cardinality
  constraints, choosing between a pairwise and a sequential-counter encoding
  automatically. `sat_reserve()` claims the caller's variable range first,
  and auxiliary variables are refused wherever a user variable is expected.
* `sat_trace_proof()` and `sat_close_proof()` record a DRAT or LRAT proof of
  unsatisfiability, checkable by external tools such as `drat-trim`.

## Bug fixes

### SMT

* Deep input no longer crashes R by overflowing the C stack (#93). The
  solver takes 10,000 levels of nesting, or fewer where the C stack is
  small, and past that `smt_assert()`, `smt_unsat_core()` and the other
  `smt_*()` functions raise an error of class `zusmt_input_too_deep`
  instead, leaving the solver usable. This covers terms that only become
  deep through `define-fun`: printing the unsat core of a 20,000-long chain
  crashed even on a normal build.
* Deep input that the #93 guard missed no longer crashes R (#96).
  `smt_check()` now decides the `define-fun` chains that crashed it, about
  100,000 long on an 8 MB C stack and 12,500 on 1 MB. A deep `(get-value)`
  is refused with `zusmt_input_too_deep`. `(get-option)` and `(get-info)`
  read back any value up to the nesting cap, where one 2,800 levels deep
  crashed on a 1 MB stack.
* The nesting cap now reads string literals as the parser does (#101). A
  `\"` inside a string is an escaped quote to the parser but ended the
  string for the cap, so input past 10,000 levels got through after one,
  and a shallow script with parentheses after one was refused. A lone
  backslash in a string, as in `(echo "a\b")`, crashed R; it is now an
  ordinary character, as SMT-LIB 2.6 says.
* `smt_check()` with a finite `timeout` too large for the clock, 1e10
  seconds or more, no longer reports `"unknown"` and a timeout at once
  (#61). The conversion to the clock's nanoseconds overflowed into the
  past. A timeout that far out is now no limit, as `Inf` is.

### SAT

* A SAT solver that CaDiCaL refused a call on part-way through can no
  longer give a wrong answer (#99). A literal refused in the middle of a
  clause left the literals before it in CaDiCaL's open clause, so the next
  `sat_add()` continued that clause and a later solve could report `"sat"`
  for an unsatisfiable formula. Such a solver is now refused by every later
  call, with an error of class `zusmt_sat_unusable`, and `print()` says so.
* LRAT proofs from `sat_trace_proof(format = "lrat")` now number the clauses
  as the CNF does, 1 to m in the order they were added, so they check
  against `write_dimacs()` of the same clauses (#97). CaDiCaL numbered them
  from a counter it shares with derived clauses, so a clause added after
  anything was derived (a unit simplifying a later clause, an earlier solve,
  a blocking clause from `sat_solutions()`) had a different number, and no
  LRAT checker accepted the proof.
* An interrupt or a `setTimeLimit()` error during `sat_add()` of a list, or
  during `sat_at_most()`, `sat_at_least()` or `sat_exactly()`, now leaves
  the solver with the whole batch or none of it (#103). A stop between two
  clauses left part of a constraint added and its auxiliary variables
  unrecorded, so a later `sat_add()` could use them.
* `sat_limit()` now bounds every solve of `sat_solutions()`, not only the
  first (#63). CaDiCaL forgets limits after each solve, so an enumeration
  under a conflict limit ran its later solves unbounded. Each solve now gets
  the full limits that were pending when `sat_solutions()` was called, and
  a solve that reaches one ends the enumeration as incomplete.
* `sat_solutions(limit = 0)` now consumes the limits set with `sat_limit()`,
  as every other enumeration does (#105). They stayed pending and bounded
  the next `sat_solve()`, which could then report `"unknown"` for a formula
  it would have decided.
* `read_dimacs()` gives the same formula in every locale (#106). It now
  reads bytes: a comment may be in any encoding, only ASCII whitespace
  separates tokens, and a UTF-8 byte order mark at the start is skipped. A
  latin1 comment was refused in a UTF-8 session, and a BOM in a C one.
  `write_dimacs()` likewise writes the same bytes everywhere: comments in
  UTF-8, which a C session wrote as `<U+00E9>` escapes, and lines ending in
  a line feed, where Windows wrote a carriage return too.
* A forked child, from `parallel::mcparallel()` or `mclapply()`, no longer
  corrupts a proof its parent is recording with `sat_trace_proof()` (#60).
  When the child garbage-collected the solver it wrote the parent's buffered
  proof steps to the file a second time. The proof now belongs to the
  process that started it: in a child the solver's proof is abandoned
  unwritten at collection, and `sat_add()`, `sat_solve()`, `sat_simplify()`,
  `sat_constrain()`, `sat_reserve()`, `sat_conclude()` and
  `sat_close_proof()` refuse with an error. Solvers that are not tracing
  work in a child as before.
* A forked child that collects a solver tracing a proof no longer writes to
  the proof's stream after closing it (#98), which on glibc was a use of
  freed memory.
* `print()` of a SAT solver restored by `readRDS()`, `load()` or
  `unserialize()` now reports in one line that the handle is no longer
  valid, instead of printing its header and then failing (#114). A solver
  does not survive serialization, and every other call on such a copy is an
  error, as before.

## Other changes

* The shared object no longer links `popen` and `pclose` (#107, #108).
  CaDiCaL's reader for compressed files called them, and on macOS OpenSMT
  ran `ps` through them to report memory. zusmt never reads a file through
  CaDiCaL and never asks for that figure, so nothing a user can call
  changes. Every rewrite of the bundled CaDiCaL now fails the re-vendor if
  it matches nothing, and a test checks the built object for
  process-spawning symbols.
* Tests and CI: the stack-guard tests straddle the guard's reserve (#112),
  the auto cardinality encoding is brute-forced past its threshold (#113),
  every C check the R layer masks is called directly (#115), the fork guard
  and limits spent before an enumeration are tested (#111, #116), a test's
  seed is scoped with withr (#110), gctorture runs the SAT tests too
  (#109, #117), and the interrupt tests land an interrupt at every site of
  an add, a solve and an enumeration through a test hook (#80).
* An interrupt already pending when `sat_add()`, a cardinality constraint
  or a solve starts now stops it before it changes the solver (#80).

# zusmt 0.1.0

* First release. Problems are written in 'SMT-LIB' text; a term-building API is
  planned for a later version.

* Fixed wrong answers under `QF_IDL` and `QF_RDL`. Their solver reads every
  atom as a difference constraint, `x - y <= c`, and checked that only with an
  `assert()` that R compiles out, so an ordinary linear constraint such as
  `(< (+ x y) z)` was misread: "sat" with a model violating the input, or
  "unsat" for a satisfiable problem. Such assertions are now refused by
  `smt_assert()` with an error of class `zusmt_unsupported_input`, and a patch
  rule makes the solver itself raise an error rather than misread one.

* `smt_model()`, `smt_unsat_core()` and `smt_interpolant()` now refuse, with
  class `zusmt_stale_result`, when the assertions have changed since the last
  check. OpenSMT keeps the last status when formulas are added, so a model for
  the previous problem used to be returned for the new one.

* A script passed to `smt_assert()` now stops at the first failing command,
  and the error names it. Upstream carried on past an error, so commands
  after the failing one had already been applied when the error was caught.

* Every error the package raises now inherits from `zusmt_error`, with a more
  specific class first (`zusmt_syntax_error`, `zusmt_smtlib_error`,
  `zusmt_unsupported_input`, `zusmt_input_too_deep`, `zusmt_stale_result`).

* Input nested more than 10,000 levels deep is refused before parsing. Deeper
  input overflowed the C stack in the solver's term builder.

* Lexer errors, such as an illegal character, now carry their diagnostic in
  the condition instead of printing it and raising "SMT-LIB syntax error".

* `smt_interpolant()` returns standard SMT-LIB numerals, `(- 1)` and
  `(/ 16 5)`, rather than OpenSMT's `-1` and `16/5`, and raises one classed
  error for logics and problems the solver cannot interpolate. The
  documentation now says which those are, and that `interpolants = TRUE` can
  stop `QF_LIA` checks from terminating without a `timeout`.

* A constant declared twice appears once in `smt_model()`.

* Strings crossing to and from the solver now declare UTF-8 rather than
  inheriting the session's encoding. SMT-LIB quoted symbols may be non-ASCII,
  and `|naïve|` previously came back marked native -- correct on a UTF-8
  session and misdecoded on any other.

* New `smt_interpolant()` returns a Craig interpolant between two groups of
  named assertions, as an R value rather than printed output. Enabling
  `interpolants = TRUE` made `(get-interpolants ...)` reachable; this makes
  its result usable.

* `smt_check()` gains `timeout`, a bound in seconds on a single solve.
  OpenSMT has none of its own -- `:timeout` is not one of its options, so
  `(set-option :timeout n)` is accepted and ignored -- which left an
  unbounded solve able to hang an R session until interrupted. The deadline is
  checked where the interrupt poll already is, in the solver's own
  `okContinue()`, so an expired bound ends the search by unwinding through its
  destructors. A timed-out solve returns `"unknown"` and warns with class
  `zusmt_timeout`; a solve that reaches an answer reports it however late.

* Fixed a crash. `(set-option :produce-unsat-cores true)` on a live solver
  segfaulted the R session as soon as a core was requested: OpenSMT decides
  whether to record a proof when the SAT solver is constructed, and setting
  the option afterwards flipped the flag with no proof behind it. Upstream
  guards `:produce-proofs` and `:produce-interpolants` against exactly this
  and omits `:produce-unsat-cores`; a patch rule adds it, so the attempt is
  now refused rather than fatal.

* New `smt_unsat_core()` reports which assertions are unsatisfiable together,
  and `smt_solver()` gains `unsat_cores` and `interpolants`. They are
  constructor arguments rather than options to set later because that is the
  only point at which they can take effect -- which is also what made unsat
  cores and Craig interpolation unreachable from R before.

* Documentation: a README and a `vignette("zusmt")` built around problems that
  run, a pkgdown reference index, and `.github/CONTRIBUTING.md` covering how to
  bump the bundled solver.
* Bundles OpenSMT v2.9.2 (commit `34bc1b8`, 2025-06-16).

* New `smt_logics()` reports the supported logics, read from the single
  definition in the C++ layer.
* All eight supported logics are now tested with both a satisfiable and an
  unsatisfiable problem, and a regression corpus of SMT-LIB files ships in
  `inst/smt2/`. Coverage, `nosuggests` and `nold` run in CI.

* Memory and UB checks (`sanitizers`, `valgrind`, `gctorture`, `rchk`, `lto`) now run in CI.
* First public API: `smt_solver()`, `smt_assert()`, `smt_check()`, `smt_model()`
  and `smt_release()`. Problems are written in SMT-LIB2 and results come back as
  R values -- a named list for models, with exact rationals attached to the
  doubles. Solver diagnostics are raised as R conditions rather than printed.

* Solver handles are external pointers with finalizers, every entry point runs
  behind one exception firewall, and a long search can be interrupted: the
  solver's own `okContinue()` is asked about pending R interrupts, so the
  search unwinds through its destructors instead of being longjmped over.

* The bundled solver is now compiled and linked, and decides problems from R.
  `src/Makevars.in`'s object list is derived from upstream's own CMakeLists by
  `tools/objects.sh`, and `tools/patches.sh` rewrites upstream's console
  output, RNG and process-exit calls to things a package may do.

* Bundled OpenSMT v2.9.2 under `src/opensmt/` (238 files), imported by
  `tools/vendor.sh`. Nothing compiles it yet -- that is the next step.

* Added `smt_toolchain()`, a build-time probe reporting the C++20 compiler,
  GMP version and thread support the package was compiled against. This is
  Stage 1 of `roadmap.md`: it establishes that R's toolchain can build what
  OpenSMT requires, ahead of vendoring the solver itself.
* Added `configure` / `configure.win`, which locate GMP and generate
  `src/Makevars`.
