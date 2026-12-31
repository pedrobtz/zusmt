# Assurance

How this package meets the shared `assurance.md` rules. CI checks this
file (r-actions `assurance.yml`), so keep the headings and table
columns as they are.

- **Statuses:** a cell is a fact, `gap #<issue>` or `n/a: <reason>`.
- **Written from the code** on 2026-12-30, in stage S4 (#45), after
  zusat merged into zusmt (#50). Each row was written by reading the
  test's assertion, not the design's promises. Where a row names an
  oracle, that test compares against something that knows the answer.
- **Two halves.** "SMT:" rows are OpenSMT's half (`smt_*`, `src/*.cc`,
  `src/vendor/opensmt/`); "SAT:" rows are CaDiCaL's (`sat_*`, `read_dimacs()`,
  `write_dimacs()`, `src/zusat.c`, `src/vendor/cadical/`).
- **No external checker runs in CI yet.** No workflow installs drat-trim,
  lrat-check, z3, cvc5 or the cadical binary, so every row that would
  need one is a gap.

## Kinds

`compiled` `untrusted-input` `spec` `lifecycle` `emits`

Evidence, kept free of code spans because this section's are read as
kinds:

- compiled: src/, with OpenSMT and CaDiCaL vendored and built into one
  shared object with hidden visibility.
- untrusted-input: smt_assert() parses SMT-LIB text, and read_dimacs()
  reads DIMACS files, that the package did not produce.
- spec: SMT-LIB 2.6 and its logics; DIMACS CNF; the DRAT and LRAT proof
  formats.
- lifecycle: the SMT and SAT solver handles are external pointers that
  outlive the call; a SAT handle owns the proof file it writes.
- emits: write_dimacs() writes CNF files, and sat_trace_proof() writes
  DRAT and LRAT proofs, that other solvers and checkers read.

## Required checks

`Where` names the workflow file under `.github/workflows/` that runs the
check. `(own)` marks a workflow of the package's own rather than a call
to r-actions.

<!-- markdownlint-disable MD013 -->
| Check | Status | Where |
| --- | --- | --- |
| sanitizers | done | native-checks.yml (UBSan clang on every pull request; UBSan gcc and gcc-asan on the schedule and a dispatch, CLAUDE.md) |
| valgrind | done | native-checks.yml (three minutes of tests on a pull request; the whole suite on the schedule and a dispatch) |
| rchk | done | native-checks.yml |
| gctorture | done | native-checks.yml (quick step on a pull request; step 100 on the schedule and a dispatch); test-api.R's step-1 test restores the step it found, so step 100 reaches every later file (#109) |
| analyzers | gap #56 | |
| alloc-failure | gap #57 | |
| mutation | gap #58 | |
| fuzz | gap #59 | |
| fuzz-reach | gap #59 | |
<!-- markdownlint-enable MD013 -->

## Boundaries

One row per boundary the package crosses, in each direction. An oracle
knows the answer:

- a conformance suite or test vectors;
- a reference implementation;
- a round trip;
- equivalent inputs compared;
- the bytes the other side received.

<!-- markdownlint-disable MD013 -->
| Boundary | Oracle | Carried by |
| --- | --- | --- |
| SMT: SMT-LIB text in, `smt_assert()` | declared answers: 11 corpus files in `inst/smt2/` with `; expect:` headers (the test stops if the corpus is missing), and a sat and an unsat probe for each of the 8 logics | tests/testthat/test-corpus.R, test-logics.R, test-api.R |
| SMT: SMT-LIB text in, `smt_assert()` | a reference solver (z3 or cvc5) agreeing on the corpus and on generated scripts | gap #66 |
| SMT: SMT-LIB text in, `smt_assert()` | external SMT-LIB benchmarks with `:status`, for `let`, `define-fun` and deep `ite` | gap #67 |
| SMT: difference-logic classifier (QF_IDL, QF_RDL) | equivalent inputs compared: 60 seeded random scripts agree with QF_LIA or QF_LRA, refused only on non-difference atoms, and models re-asserted into the general solver | tests/testthat/test-difference-logic.R |
| SMT: check status out | declared answers (corpus, probes); a pigeonhole instance that cannot finish in time for the timeout; the `arm_test_interrupt` hook for interrupts | tests/testthat/test-corpus.R, test-timeout.R, test-interrupt.R |
| SMT: check status out, textual `(check-sat)` | an interrupt during `smt_assert("(check-sat)")` must signal, as `smt_check()` does | gap #62 |
| SMT: diagnostics out, classed conditions | the declared class for each crafted input, with a negative control (`echo "(error ...)"` is not an error) | tests/testthat/test-api.R, test-unsat-core.R, test-interpolant.R, test-difference-logic.R |
| SMT: R strings in, translated to UTF-8 | UTF-8-marked input round-trips to the same name | tests/testthat/test-encoding.R |
| SMT: R strings in, translated to UTF-8 | a latin1-marked script gives the same model names as its UTF-8 twin | gap #72 |
| SMT: UTF-8 out (model names, core terms) | round trip, `Encoding()` is `"UTF-8"` and `validUTF8()`; ASCII stays unmarked | tests/testthat/test-encoding.R |
| SMT: model values out | LIA and LRA bounds re-checked by hand and `exact == "1/3"`; IDL and RDL models re-asserted into QF_LIA or QF_LRA and checked sat | tests/testthat/test-api.R, test-difference-logic.R |
| SMT: model values out | every sat corpus file's model asserted into a fresh solver (or z3) by substitution, for every logic | gap #68 |
| SMT: model values out, numerals above 2^53 | the `exact` string equals the input and the double is the nearest | gap #69 |
| SMT: unsat core out | one hand-declared answer on a 3-assertion example | tests/testthat/test-unsat-core.R |
| SMT: unsat core out | the returned core re-solved alone is unsat (and z3 agrees) | gap #70 |
| SMT: interpolant out, and back in | by definition: A implies I and I and B is unsat, with I re-parsed; degenerate cases give `false`; the checker is OpenSMT itself | tests/testthat/test-interpolant.R |
| SMT: interpolant out | the same definition checked by z3 | gap #71 |
| SMT: logic name in | `smt_logics()` is set-equal to the probe list, and QF_BV is refused | tests/testthat/test-logics.R, test-api.R |
| SAT: R to C, every `zusat_*` entry point | each C check the R layer masks, called directly: wrong type, NA, 0, one past the variable ceiling either way and the ceiling itself, option and limit arguments, a batch that is not a list or a malformed auxiliary range, a solve's constraint and limits, a proof's scratch path, a reserve outside 0 to the ceiling, a proof begun after configuring, results with no solve behind them | tests/testthat/test-sat-boundary.R |
| SAT: DIMACS read, `read_dimacs()` | conformance corpus: 50 upstream CaDiCaL instances with upstream-declared answers (`inst/extdata/cadical/expected.tsv`), read and solved; hand cases (SATLIB trailer, a clause spanning lines) | tests/testthat/test-sat-corpus.R, test-sat-dimacs.R, test-sat-soundness.R |
| SAT: DIMACS read, `read_dimacs()` | the corpus test fails, rather than skips, when the corpus is missing | gap #73 |
| SAT: DIMACS read, `read_dimacs()`, corrupt input | each refused by class: a NUL in a clause and in a comment, against the same bytes without it; gzip, bzip2, xz and zstd cut at half, 4 bytes short and 1 byte short; a flipped bit; a gzip stream damaged so that it never ends (fixtures/never-ends.cnf.gz, which the connection decodes to the right length with no warning) and a gzip trailer claiming 4 GiB; a second gzip or bzip2 stream, or bytes after one; and the intact compressed files read equal to their plain twin | tests/testthat/test-sat-dimacs.R |
| SAT: DIMACS read, `read_dimacs()`, locale | equivalent inputs compared: the same bytes read under `LC_CTYPE` C and UTF-8 give the same formula (latin1 and UTF-8 comments, a leading BOM) or the same class of error (a no-break space, a fullwidth digit, an inner BOM) | tests/testthat/test-sat-dimacs.R "the same bytes read the same way in every locale" |
| SAT: DIMACS write, `write_dimacs()` | round trip through the package's own reader | tests/testthat/test-sat-dimacs.R |
| SAT: DIMACS write, `write_dimacs()`, locale | the bytes received: a UTF-8 and a latin1 comment written under C and under UTF-8 give the same file, equal to the expected UTF-8 with LF line ends, which reads back to the formula in both | tests/testthat/test-sat-dimacs.R "write_dimacs() writes the same bytes in every locale" |
| SAT: DIMACS write, `write_dimacs()` | the cadical binary or drat-trim parses every written corpus file | gap #74 |
| SAT: status out | upstream-declared answers on 50 instances, and pigeonhole | tests/testthat/test-sat-corpus.R, test-sat-solver.R |
| SAT: model out, `sat_solve()` and `sat_value()` | an independent evaluator in R, `satisfies_all()`, on every sat corpus instance and on hand formulas | tests/testthat/test-sat-corpus.R, test-sat-solver.R, test-sat-soundness.R |
| SAT: failed assumptions out | solving again with only the failed subset is unsat | gap #75 |
| SAT: `sat_fixed()` out | hand-declared answers (a unit, its consequence, NA for a free literal) | tests/testthat/test-sat-controls.R |
| SAT: DRAT text proof out | drat-trim reports `s VERIFIED`, but it is installed in no workflow, so these tests skip in CI | gap #76 |
| SAT: DRAT binary proof out | equivalent inputs compared: the binary proof decodes to exactly the text proof's steps, with a CRLF negative control | tests/testthat/test-sat-proof.R |
| SAT: LRAT proof out | an LRAT checker in R, independent of CaDiCaL, checks every step hint by hint against `write_dimacs()` numbering: a unit that simplifies a later clause, adds after a solve, 30 seeded random formulas added in three parts, an enumeration's blocking clauses, text and binary, with CaDiCaL's own numbering and a corrupted hint as negative controls | tests/testthat/test-sat-lrat.R |
| SAT: LRAT proof out | lrat-check or cake_lpr accepts each LRAT proof; test-sat-lrat.R runs lrat-check when it is on the PATH, and no workflow installs it | gap #77 |
| SAT: cardinality encodings, R to CNF | brute force: the admitted set equals the expected set for every n in 1 to 5 and k in 0 to n, for at most, at least and exactly, both encodings and auto; and auto past its threshold, where it takes the sequential counter, at n = 8 for each kind (#113) | tests/testthat/test-sat-cardinality.R |
| SAT: enumeration, `sat_solutions()` | brute-force model sets (with a constraint), `satisfies_all()` on each model, distinctness, projection counts | tests/testthat/test-sat-enumerate.R, test-sat-soundness.R |
| SAT: option names in, `sat_option()` | CaDiCaL's own option table (`zusat_option_range`), and a get and set round trip; `factor`, `factorcheck` and `checkfrozen` refused, and a cardinality encoding counted and solved after the refusal | tests/testthat/test-sat-controls.R, test-sat-soundness.R, test-sat-refusal.R |
| SAT: limit names in, `sat_limit()` | each name in the R list is valid in CaDiCaL's limit table | gap #78 |
<!-- markdownlint-enable MD013 -->

## Objects

One row per object that outlives the call that made it. "Sequences" is
the test of its out-of-order use. The guard columns name the test, or
say why the guard cannot apply.

<!-- markdownlint-disable MD013 -->
| Object | Sequences | Fork | Unwind | Owner |
| --- | --- | --- | --- | --- |
| SMT: solver handle (`SolverHandle`, external pointer) | use after release and release twice (test-handles.R, test-api.R "a released solver reports itself and refuses work"); solve after an error (test-api.R "a failing script stops at the failing command"); wrong tag (test-handles.R, test-boundary.R) | n/a: owns no OS resource, so a child's finalizer frees only its copy-on-write copy | `with_firewall` turns C++ exceptions into R conditions, and `unwind_protect` covers R allocation (test-handles.R "a C++ exception arrives as an R condition"; gctorture) | finalizer and `smt_release()`, both through `finalize_solver`, which clears the pointer |
| SMT: solver handle, after an interrupt or a timeout | gap #79 | n/a: as above | n/a: as above | n/a: as above |
| SAT: solver handle (`zusat_handle`, external pointer) | stale state after a change (test-sat-soundness.R "adding a clause invalidates the model"); a bad batch leaves the formula unchanged; a limit lasts one solve (test-sat-controls.R); `sat_reserve()` past n_vars after a solve invalidates the model, the failed assumptions and the conclusion (test-sat-soundness.R); a foreign pointer is refused (test-sat-soundness.R, test-handles.R) | n/a: memory only, safe under copy-on-write; its proof file is the next row | gap #81 | finalizer only (`onexit = TRUE`): closes the proof, releases CaDiCaL, frees and clears |
| SAT: solver handle restored from serialization | every call refused with "no longer valid" after `unserialize()` and `readRDS()`, and `print()` reports it in one line (test-handles.R "a SAT solver restored by unserialize() or readRDS() is refused") | n/a: no solver behind it | n/a: refused before any native work | n/a: the copy owns nothing; the original's finalizer frees the solver |
| SAT: solver handle, interrupted solve and reuse | the test hook (#80) interrupts a solve at the terminator's first poll and a simplify at each of a spread of its polls: each raises `zusmt_sat_interrupted`, the handle stays usable, and a later solve decides (test-sat-interrupt.R) | n/a: as above | gap #81 | n/a: as above |
| SAT: `sat_solutions()` interrupted part-way | an interrupt landed by the test hook (#80) at a spread of the enumeration's sites, solve entries, blocking adds and terminator polls: each raises `zusmt_sat_interrupted`, the condition's `solutions` are incomplete, and with a second enumeration make exactly the brute-force set; under a constraint, none is left pending (test-sat-interrupt.R, #104) | n/a: as above | the loop is the promise of a `tryCatch()` in the function's frame, so its handlers see how far it got | n/a: as above |
| SAT: solver handle, reuse after a CaDiCaL contract error | a literal refused mid-clause, inside a batch and inside an encoding: every later call is refused with `zusmt_sat_unusable`, never answered (test-sat-refusal.R "a solver CaDiCaL refused mid-clause is unusable, never wrong (#99)", "a refusal inside a batch or an encoding leaves the solver unusable (#99)") | n/a: as above | the busy flag is set before each state-changing call into CaDiCaL and left set by a longjmp out of it; the finalizer still closes the proof (test-sat-refusal.R "a traced solver that became unusable still closes its proof file (#99)") | n/a: as above |
| SAT: proof `FILE*` owned by the handle | close twice, close never opened, trace twice, abandoned proof closed at collection, unwritable path (test-sat-proof.R) | owner PID recorded at each trace; in another process the finalizer abandons the stream (`/dev/null` under the descriptor, then `fclose`) and every call that writes a step or closes is refused: close, solve, add, simplify, constrain, reserve and conclude (test-sat-proof.R "a forked child that collects a tracing solver leaves the proof intact", "a forked child cannot write to or close the parent's proof"); CaDiCaL's side is closed before the stream, so a release that traces deferred deletions writes nothing (test-sat-fork.R "a child collects a traced solver whose release writes, without harm (#98)", a child that runs its finalizer to the end on a formula whose release traces, with the ASan legs as the oracle for the write) | the file is recorded before `ccadical_trace_proof`, so a failure there still leaves it owned; on an R error mid-solve it stays open until `sat_close_proof()` or the finalizer | `sat_close_proof()` and the finalizer, CaDiCaL's side first, then `fclose` |
| SAT: proof `FILE*`, trace after close | gap #65 | the guard above: the PID is recorded again at each trace | n/a: no native frame between the calls | n/a: as above |
| SAT: per-solver R environment (auxiliary ranges) | a collision with an auxiliary variable is refused, and a cardinality constraint that cannot be encoded adds nothing (test-sat-soundness.R); an interrupt landed by the test hook (#80) at every site of a sequential encoding and of a `sat_add()` batch leaves every clause and the range, or none and no range, and the solver takes the batch afterwards (test-sat-interrupt.R, #103) | n/a: an R object | n/a: no native state | R's garbage collector, through the pointer's protected slot |
| SMT: process-wide native state (deadline, interrupt flag, capture buffer, random stream) | an expired deadline does not bound the next solve (test-timeout.R); capture is reset after an error (test-api.R) | n/a: per process | RAII scopes reset it on an exception | static storage, for the life of the process |
| SMT: process-wide random stream shared by every handle | gap #88 | n/a: per process | n/a: no native frame | n/a: static storage |
<!-- markdownlint-enable MD013 -->

## Limits

One row per limit the package enforces. "Straddled by" is the test of
`limit - 1`, `limit` and `limit + 1` on every path that reaches it.

<!-- markdownlint-disable MD013 -->
| Limit | Unit | Straddled by |
| --- | --- | --- |
| SAT: `ZUSAT_MAX_VAR` (1e7), every path (`sat_add`, assumptions, `sat_constrain`, `sat_fixed`, `sat_value`, `read_dimacs`, `sat_reserve`, cardinality auxiliaries) | variable index | gap #83 |
| SAT: `sat_limit()` value range, up to `.Machine$integer.max` | count or rounds | tests/testthat/test-sat-soundness.R "limits that do not fit an integer are rejected" (integer.max accepted, 2^31 refused, fractions refused) |
| SAT: `sat_limit()` behaviour, every name, at the instance's conflict count | conflicts, decisions, ticks, polls, rounds | gap #89 |
| SAT: `sat_limit()` across `sat_solutions()` | solves | tests/testthat/test-sat-enumerate.R "sat_limit() bounds every solve of sat_solutions()" (a conflict limit of 0 stops the second solve as unknown; the limit is consumed afterwards; no limit and a large one enumerate everything) |
| SAT: `sat_limit()` consumed by `sat_solve()` or `sat_simplify()` before `sat_solutions()` | solves | tests/testthat/test-sat-enumerate.R "a limit consumed by sat_solve() or sat_simplify() does not bound sat_solutions()" (a conflict limit of 0 spent by either leaves the enumeration complete) |
| SAT: `sat_option()` per-option range (CaDiCaL's table) | option value | gap #84 |
| SAT: cardinality `k`, 0 to `.Machine$integer.max` | literals true | tests/testthat/test-sat-cardinality.R (-1 refused, 0 to n by brute force, n + 1 unsat, integer.max accepted, 2^31 refused) |
| SAT: auto-encoding threshold, `choose(n, k + 1) <= 64` | clauses | gap #85 |
| SAT: `sat_solutions(limit)` | solutions | gap #64 |
| SAT: `sat_solutions(limit = 0)` and the pending `sat_limit()` | solves | tests/testthat/test-sat-enumerate.R "sat_solutions(limit = 0) consumes pending limits too (#105)" (a conflict and a decision limit of 0: held, the next solve is unknown; after the enumeration, none pending and the solve decides), "an enumeration leaves no limit pending, whatever its limit (#105)" (limit 0, 1 and Inf) |
| SMT: `smt_check(timeout)` | seconds | tests/testthat/test-timeout.R (0 refused, 1e-9 accepted, NA and negative refused, Inf means none) |
| SMT: `smt_check(timeout)`, the upper end (`steady_clock`'s range, about 9.22e9 s) | seconds | tests/testthat/test-timeout.R "a finite timeout too large for the clock is no deadline" (1e9, 0.999 and 1.001 of 2^63 ns, 1e10, 1e300 and the largest double each solve to the answer, with no warning) |
| SMT: `kMaxNesting` (10000) | parenthesis depth | tests/testthat/test-api.R "the nesting cap is exact" (9999 and 10000 run, 10001 refused with `zusmt_input_too_deep`); "the nesting cap reads strings as the lexer does" (10000 and 10001 around and after `\"`, `\\`, `\\\"` and 5,000 `)` in a string) and "a lone backslash in a string literal is itself" (#101) |
| SMT: C stack guard (`kStackReserve`, 256 KB below the budget) | bytes of C stack | tests/testthat/test-api.R "the guard straddles kStackReserve" (budgets of the reserve less 1 and the reserve refuse 20 levels, the reserve plus 256 KB runs them) and "the guard arms with the budget less kStackReserve" (`stack_usable()` at, below and above the reserve, and the 1 MB `kStackFallback` when neither R nor the OS says; #112); "on a small C stack the guard raises a classed error" (a 512 KB budget: 20 levels run; 10,000 levels and a 5,000-long define-fun core refused with `zusmt_input_too_deep`), "a 20,000-long define-fun chain" and "where R does not know the stack" (the OS figure, against R's); on a real 1 MB stack in a child `Rscript`, tests/testthat/test-deep-input.R (define-fun chains of 20,000 and 150,000 decided sat then unsat, option and info values 2,799 and 9,999 deep read back whole, a 20,000-deep `(get-value)` printed or refused, each crashing R before #96) |
| SMT: condition message buffer (4096) | bytes | gap #87 |
| SMT: supported logics (8) | logic name | tests/testthat/test-logics.R, test-api.R (every logic solved both ways; QF_BV refused) |
<!-- markdownlint-enable MD013 -->
