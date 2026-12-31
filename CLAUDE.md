# CLAUDE.md

<!-- r-skills: shared-rules -->

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Purpose

`zusmt` is an R package whose reason to exist is to **vendor OpenSMT** (the SMT solver from
usi-verification-and-security/opensmt) and expose it to R. The R layer is a thin wrapper; nearly all
of the work is in `src/` — getting a third-party C++ codebase to build reliably under `R CMD INSTALL`
on Linux, macOS and Windows (see the CI matrix in [R-CMD-check.yaml](.github/workflows/R-CMD-check.yaml)).

## Current state

Stages 1–6 of [roadmap.md](roadmap.md) are done: the package has a working public API.
`smt_solver()`, `smt_assert()`, `smt_check()`, `smt_model()`, `smt_unsat_core()`,
`smt_interpolant()` and `smt_release()` take SMT-LIB2 text and return R values. Stage 7 (sanitizers, valgrind, gctorture, rchk, coverage) and Stage 8 (README,
vignette) are next.

A term-building API over `Logic`/`MainSolver` -- Stage 0's option (b) -- is **deferred past
0.1.0**, recorded as Stage 10 of [roadmap.md](roadmap.md). Do not start it as though it were an
oversight; it is a decision. `RInterpret::theLogic()` is the entry point it would build on.

The API is deliberately a front end to the solver's own language: `smt_assert()` accepts any
SMT-LIB2 commands, not only assertions. Two things make that work and are easy to break:

- **Results are read from the solver, not from its output.** `Interpret` prints its answers;
  `Interpret::getMainSolver()` is public, so [src/solver.cc](src/solver.cc) reads status and model
  from there. `logic` and `user_declarations` are protected and reached by subclassing `Interpret`
  in our own code — deliberately not by patching the vendored header, so a bump does not disturb it.
- **Some options can only be set before the solver exists**, and those are `smt_solver()`
  arguments, not something to `(set-option)` later. OpenSMT allocates the SAT solver's
  `ResolutionProof` in its constructor from `produce_proof()`, so `:produce-unsat-cores`,
  `:produce-interpolants` and `:produce-proofs` are meaningless afterwards -- and the first of
  those used to *segfault* rather than say so, because upstream's `isPreInitializationOption()`
  listed the other two and not it. Patch rule 12 adds it. `C_solver_new()` sets these on the
  config before `(set-logic)`, which is the only window there is.
- **Diagnostics are captured and raised as conditions.** `zusmt::begin_capture()` redirects the
  shim's streams into a buffer, and `run_script()` turns a reported error — or a parse failure —
  into an exception the firewall converts to an R error. Output written with `Rprintf` is *not*
  captured, which is why patch rules route the parser's and the lexer's syntax errors through
  `zusmt::rerr()` instead.
- **Scripts run one command at a time.** `run_script()` parses, then calls `RInterpret::command()`
  per top-level command and stops at the first error — upstream's `execute()` carries on, which
  left later commands applied behind a caught error. It also tracks
  `SolverHandle::result_current`, cleared by any command that can change the assertions, so a
  model, core or interpolant from an earlier check is refused rather than reported for a changed
  problem. Printed output is *returned* to R and written by `smt_assert()`, not printed from C++.
- **Classed errors.** Throw `zusmt::condition_error(class, message)` (src/boundary.h) for an error
  callers should be able to catch by class; the firewall raises it through `raise_condition()` in
  R as `c(class, "zusmt_error", "error", "condition")`. R API calls that can longjmp while C++
  objects are alive go through `zusmt::unwind_protect()` (the cpp11 pattern).
- **Difference logic is checked, not assumed.** `QF_IDL`/`QF_RDL` are decided by `STPSolver`,
  whose `parseRef()` misreads any atom that is not `x - y <= c` (its guard is an `assert()`).
  `RInterpret::command()` refuses such assertions before they reach the solver, and patch rule 13
  makes `parseRef()` throw as a backstop; both use the one predicate in
  [src/difference_logic.h](src/difference_logic.h).

Stopping a solve -- by interrupt or by `smt_check(timeout =)` -- goes through the solver's own
`okContinue()`, patched to call `zusmt::should_stop()`. Nothing may stop a search by longjmp or
by any asynchronous means: the search must unwind through its own destructors or it leaks the
solver's heap. Two consequences that are easy to get wrong. The bound only binds where
`okContinue()` is called, so preprocessing and a single long theory propagation overrun it, and
a problem decided in preprocessing never consults it at all. And an expired clock does **not**
mean the search was stopped -- `C_solver_check()` reports a timeout only when the status is also
undecided, because a deadline can expire just before the solver finishes and a decided answer is
valid however late it is.

Strings crossing the boundary carry a **declared** encoding, not the session's. SMT-LIB quoted
symbols may be non-ASCII (`|naïve|` is legal and reaches the model, the core and the interpolant),
so `src/solver.cc` reads arguments with `Rf_translateCharUTF8()` and builds results with
`Rf_mkCharCE(..., CE_UTF8)` via the `utf8_arg()`/`utf8_string()` helpers. Plain `CHAR()` and
`Rf_mkChar()` round-trip correctly on a UTF-8 session by coincidence and misdecode elsewhere. The
exceptions still using the native forms are ASCII by construction -- the logic name, which is
matched against `kSupportedLogics`, and that array itself.

## Adding a regression case

Drop a `.smt2` file in `inst/smt2/` with two header comments; `test-corpus.R` picks it up with no
edit, and fails if either header is missing or malformed.

```
; logic: QF_LIA
; expect: unsat
```

`expect:` is `sat`, `unsat`, `unknown`, or `unsupported` for input the logic must refuse with
`zusmt_unsupported_input` rather than answer.

The supported logics are defined **once**, in `kSupportedLogics[]` in [src/solver.cc](src/solver.cc).
`smt_logics()` reads that array, and the documentation, the corpus header check and `test-logics.R`
all derive from it — so adding a logic to the array without a sat and an unsat probe fails the suite.
Do not restate the list anywhere; a second copy agreeing with a third is a tautology, not a check.

## Generated files that R CMD check will not catch

`man/*.Rd` is generated from roxygen comments *and from `DESCRIPTION`* —
`man/zusmt-package.Rd` carries the author and maintainer. Editing `DESCRIPTION` alone leaves the old
value in the documentation that ships, and `R CMD check` does not compare the two, so CI stays green
with the package contradicting itself. Run `devtools::document()` after touching `DESCRIPTION`,
not only after touching roxygen blocks.

`NAMESPACE` is generated the same way; `src/Makevars` and `src/Makevars.win` come from `configure`.

## Vendored sources

Both trees live under `src/vendor/` (`opensmt/` and `cadical/`), and `src/vendor/PROVENANCE` gives
each one's upstream, tag, commit, patch script and that script's checksum. `tools/provenance.sh`
writes it from the manifests and the scripts at every re-vendor, and both verify scripts run
`tools/provenance.sh --check`.

**An exception to the shared native-code rule, decided by the maintainer on 2026-12-30.** The rule
asks for local patches as `.patch` files in `tools/patches/`, applied to upstream and checked as
"upstream plus exactly these patches". Here the patches are two scripts of checked substitutions,
`tools/patches/opensmt.sh` (OpenSMT's 27 numbered rules) and `tools/patches/cadical.sh`. That is
deliberate: a rule matches a pattern and fails the re-vendor when it stops matching, where a hunk
misapplies or rejects on any upstream edit nearby. The check is the same one the rule asks for:
`tools/vendor/verify` and `tools/vendor/cadical/verify` compare the patched tree with the checksums
of upstream plus exactly these rules, and PROVENANCE pins each script by checksum. Do not rewrite
the rules as diffs.

`src/vendor/opensmt/` is generated. Never edit it by hand: `tools/vendor/verify` and the `vendor` workflow
both exist to catch exactly that, and a hand edit is lost at the next bump.

```sh
# bump: edit OPENSMT_VERSION in tools/vendor.sh, then
BISON=/usr/local/opt/bison/bin/bison ./tools/vendor.sh   # macOS system bison is 2.3; upstream needs >= 3.0
./tools/vendor/verify
```

`tools/vendor.sh` runs three steps after the import, and each matters:

- `tools/patches/opensmt.sh` rewrites what R forbids — console writes, the system RNG, `exit`/`abort` — onto
  the shim in [src/r_compat.h](src/r_compat.h). Every rule asserts it changed something, so a bump
  that moves a call site fails the re-vendor rather than silently leaving it.
- `tools/objects.sh` regenerates the object list in `src/Makevars.in` **from upstream's
  CMakeLists.txt files**, not from `find`: v2.9.2 ships four `.cc` files it does not build, and they
  do not compile.
- patch rule 17 marks the seven zero-size trailing arrays (`T args[0]`, `Clause::data`, ...) with
  `__extension__`. GCC's `-Wpedantic` flags each one as a significant install warning, which fails
  the `ubuntu-gcc16` and Windows legs; clang accepts the idiom silently. The layout must not
  change (sizes are `sizeof(Class)` plus the tail), so no `[1]` and no flexible array member.
  After a bump, check with `x86_64-w64-mingw32-g++ -Wall -pedantic -fsyntax-only`.
- checksums are taken last, over the patched tree, excluding `.o` files — R compiles in place, so a
  built tree carries objects inside `src/vendor/opensmt/`.

**Check Windows before pushing.** mingw is LLP64 (`long` is 32 bits, unlike every other platform in
the matrix) and lacks POSIX headers and functions upstream assumes. Porting v2.9.2 took five CI
round-trips — a missing header, a missing typedef, an LLP64 cast, then `dprintf`/`asprintf` — before
`tools/check-mingw.sh` existed to find the whole class at once:

```sh
brew install mingw-w64
./tools/check-mingw.sh            # compile errors: missing headers, LLP64 widths, absent functions
./tools/check-mingw.sh --link     # also links the objects: duplicate definitions, e.g. class-scope thread_local
```

`--link` is slower and exists because the compile stage cannot see link failures: a class-scope
`thread_local` of non-trivial type compiles everywhere and links nowhere on mingw, which cost a
round trip of its own.

Re-running on a clean checkout must leave `git status` clean — that is the reproducibility property
the guard depends on. A PR that changes a file under `src/vendor/opensmt/` without changing
`tools/vendor/manifest.tsv` and `tools/vendor/checksums.sha256` fails the `vendor` workflow.

## The SAT half (from `zusat`)

`zusat` 0.1.0 joins this package in 0.2.0 ([roadmap.md](roadmap.md), "v0.2.0 — SAT joins"). The
`sat_*` functions, `read_dimacs()` and `write_dimacs()` are a second API over a second bundled
solver, CaDiCaL, in the same shared object as OpenSMT. They are deliberately **not** a mode of
`smt_solver()`: the two take different inputs (DIMACS integer literals against SMT-LIB text), return
different results, and have different extras (enumeration, cardinality and DRAT or LRAT proofs
against interpolants and theories). Do not merge them behind one handle.

Layout: `R/sat-*.R`, `tests/testthat/test-sat-*.R` and `helper-sat-*.R`, `src/zusat.c`,
`src/zusat.h`, `src/zusat_options.cpp`, `src/zusat_proof.cpp` (LRAT renumbering, #97), and the vendored tree in `src/vendor/cadical/`. The `.Call` names (`zusat_*`), the C prefix and the `ZUSAT_*` macros are
internal and keep `zusat`'s names. None clashes with this package's `C_*` routines, and both sets
are registered in `src/init.cc`.

**The SAT and SMT handles must not be interchangeable.** Each half checks its own external pointer's
tag before dereferencing it. `handle_from()` in `src/zusat.c` refuses any pointer whose tag is not
the symbol `zusat_solver`, and the SMT side refuses a pointer that is not its own. Without the tag
check, any external pointer, such as a registered routine's address or the other half's handle, was
read as a `zusat_handle` and crashed R. At the R level, `check_solver()` tests `inherits(x,
"zusmt_solver")`, so the SAT classes (`zusmt_sat_solver` after Stage S3) must never inherit from it.
A test passes a handle of each kind to the other's functions.

**`ZUSAT_MAX_VAR` (10,000,000, in `src/zusat.h`).** CaDiCaL allocates per-variable arrays densely up
to the largest index it has seen, and rejects only `INT_MIN` itself. So a stray large literal, such
as a row id, a hash or `INT_MAX`, has it ask for billions of slots, and the OS kills the process
with no R error. Every literal and every `sat_reserve()` is checked against the cap. R reads the
value through `zusat_max_var_get()` and never restates it.

**The handle owns more than the solver.** It holds the proof `FILE*`, because CaDiCaL wraps it with
`close_file = 0` and never closes it. The finalizer flushes CaDiCaL's side first, and only if
tracing started, then `fclose()`s it, so an abandoned proof is closed rather than truncated or
leaked. The proof file is opened `"wb"`: the binary DRAT encoding writes raw bytes, and a
variable-byte literal can be `0x0A`. A proof can only be started on a fresh solver (CaDiCaL's
`CONFIGURING` state), because one begun later records only part of the derivation. The interrupt
flag lives in the handle too, since its address is CaDiCaL's terminator state, and a stack slot
would dangle after a longjmp. The handle also caches enough state (`configuring`, `last_status`,
`concludable`, `constraint_pending`) to refuse an illegal call before CaDiCaL's `REQUIRE` fires.
Every call that moves CaDiCaL out of a decided state must call `invalidate()`.

**`zusat_options.cpp` exists for two reasons.** CaDiCaL's C API cannot say whether an option name is
known or what its bounds are: it treats an unknown name as a silent no-op returning 0, and clamps an
out-of-range value without saying so. Only C++ can read the option table. The file is also the
package's own C++ translation unit beside `zusat.c`. It includes `"cadical/internal.hpp"`, and there
is no `-Icadical`, so CaDiCaL's headers (`config.hpp`, `options.hpp`, `version.hpp`, `random.h`, …)
stay out of OpenSMT's include path.

**CaDiCaL's `-D` flags** (`PKG_CPPFLAGS` in `src/Makevars.in`). Each replaces something CaDiCaL's
own `./configure` would detect or generate. Only `NDEBUG` appears in OpenSMT, and R defines it
anyway.

| Flag | Why |
| --- | --- |
| `NBUILD` | Skip `build.hpp`, which upstream generates with a script that needs git; `version.cpp` then uses a compiled-in version. |
| `NDEBUG` | No assertions, as `./configure` without `--check`. |
| `QUIET` | Compile out the verbose logging machinery. |
| `NTRACING` | Compile out proof-tracing support the package does not expose. |
| `NUNLOCKED` | No `getc_unlocked`/`putc_unlocked`. |
| `NFLEXIBLE` | A fixed `literals[2]` in `Clause` instead of the flexible array member ISO C++ forbids, which is a `-Wpedantic` WARNING on the full profile's legs. |

Windows also needs `-lpsapi` (CaDiCaL's `resources.cpp` calls `GetProcessMemoryInfo`), and Unix must
not get it. `configure` and `configure.win` write one `Makevars.in`, so the library reaches the
Windows build through a placeholder that only `configure.win` fills.

**C++20 and `<tuple>`.** `zusat` pinned `CXX17` because at C++20 libstdc++ 12 stops providing
`std::tuple` to `vivify.cpp` transitively, which broke the `ubuntu-clang` container. One package has
one `CXX_STD`, and OpenSMT needs C++20, so a rule added `#include <tuple>` until upstream
`rel-3.1.1` added it itself; the rule went with that bump (S6). Only the
`ubuntu-clang` container shows the error, and it runs only in the full profile. `R-CMD-check.yaml`'s
`container-makevars` sets `CXX20FLAGS += -U__DEPRECATED` for that container's libstdc++ 12, which
flags its own `get_temporary_buffer` inside CaDiCaL's `std::stable_sort`. It must be the
per-standard variable: R ignores `CXXFLAGS` for a package that declares `CXX_STD`.

**Vendoring CaDiCaL.** `src/vendor/cadical/` is generated. Never edit it by hand.

```sh
# bump: pass the new ref, then
./tools/vendor-cadical.sh rel-3.1.1
./tools/vendor/cadical/verify
```

`tools/vendor-cadical.sh` copies upstream's `src/` without `cadical.cpp`, `mobical.cpp` (each has a
`main()`) and `ipasir.cpp`. It takes CaDiCaL's regression instances of at most 8 KB into
`inst/extdata/cadical/`, with their expected outcomes from upstream's `run.sh`, not from whether a
`.sol` file exists. Then it runs `tools/patches/cadical.sh`, writes
`src/vendor/cadical/objects.mk` (an explicit list, since R CMD check flags `$(wildcard)`), and records
`VENDORED`, `manifest.tsv` and `checksums.sha256` under `tools/vendor/cadical/`. The patch script is
a set of substitutions, as OpenSMT's `tools/patches/opensmt.sh` is. It reroutes CaDiCaL's stdio writes to
`Rprintf`/`REprintf`, its `abort()`/`exit()` to `Rf_error` through `ZUSAT_FATAL`, makes
`File::read_pipe` fail instead of calling `popen` (and `File::close` call `fclose` where it called
`pclose`), so no subprocess call is compiled, adds the `<time.h>` that `resources.cpp` needs for
`CLOCK_MONOTONIC` under libc++ (the `clang23` leg), fixes `walk.hpp`'s 8-byte `ClauseOrBinary` for
64-bit Windows (an LLP64 test and MinGW's MSVC bit-field layout broke its `static_assert`), and appends to
`ccadical.cpp` an accessor for the C handle's `Solver*`, so `zusat_proof.cpp` can connect a proof tracer
(#97). Each rule goes
through the script's `rule` function, which counts what it changed and fails the re-vendor unless that
is the number expected, so a rule that stops matching cannot pass quietly; the `<time.h>`,
`walk.hpp` and `ccadical.cpp` rules also refuse to run once upstream has the line, as the two that `rel-3.1.1` retired
did (`#include <tuple>` in `vivify.cpp`, and the `Flags` bits valgrind reported, zusat#30). The closing
guard asserts the end state: no bare `printf`, `abort`, `exit` or write to a std stream, and no
`popen`, `pclose`, `fork`, `exec*` or `system` call. Prepending the include keeps each file's final
newline; the vendored files end as upstream's do. `tests/testthat/test-abi.R` checks the built shared
object for undefined `popen`, `pclose`, `system`, `fork` and `exec*` symbols (OpenSMT's macOS
`memUsed()` called `popen` too; rule 6 of `opensmt.sh` drops it). It is not "vendored
unmodified", and `inst/COPYRIGHTS` says so. A second run on a clean checkout must leave `git status`
clean.

**Two things that bite users.** `"unknown"` is not a weaker `"unsat"`: the solver stopped inside a
`sat_limit()` without deciding. And enumeration stops at `limit`, so a truncated result looks
exactly like an exhaustive one. `sat_complete()` tells them apart.

**Errors.** The SAT half raises bare `stop()` and `Rf_error()`, not `zusmt_error` subclasses.
Classing them (`zusmt_sat_error` under `zusmt_error`) changes what callers catch, so it waits until
after 0.2.0 (`zusat#25` R9, carried into #31).

## Commands

```r
devtools::load_all()                    # compile src/ + load; the main dev loop
devtools::document()                    # regenerate NAMESPACE + man/ from roxygen
devtools::test()                        # run all tests
devtools::test(filter = "solver")       # run tests/testthat/test-solver.R only
testthat::test_file("tests/testthat/test-solver.R")
devtools::check()                       # full R CMD check, as CI runs it
pkgdown::build_site()                   # site is published from _pkgdown.yml
```

Compiled-code changes are only picked up by a fresh `load_all()`; when Makevars or vendored sources
change, `devtools::clean_dll()` first. `R CMD INSTALL --preclean .` is the reliable fallback.

## Vendoring constraints to respect

- **Sources must be in-tree and self-contained.** CRAN/`R CMD check` builds `src/` with R's own
  toolchain (`Makevars`/`Makevars.win`), not the upstream CMake build. Vendored code is compiled by
  listing its sources, not by invoking CMake at install time; no network access during install.
- **Keep vendored code unmodified where possible.** Vendored code lives under `src/vendor/`, with
  the upstream licence and a record of the imported version and commit (`src/vendor/<lib>/LICENSE`,
  `inst/COPYRIGHTS`, `src/vendor/PROVENANCE`), and add it to `.Rbuildignore` only if it must not
  ship. Local patches should be few, documented, and reapplicable when the vendored version bumps.
- **External dependencies are the hard part.** OpenSMT needs C++17 and GMP; anything not bundled must
  be discoverable via `configure`/`configure.win` and declared in `SystemRequirements:` in DESCRIPTION.
  Decide bundle-vs-link before writing build glue — it determines the whole `src/` layout.
- **The R/C++ boundary stays narrow.** Solver state lives behind external pointers with finalizers;
  upstream exceptions must never cross into R unhandled, and upstream must not call `exit()`/`abort()`
  or write to stdout on a check run. Registration goes through `@useDynLib zusmt, .registration = TRUE`
  (already set in [R/zusmt-package.R](R/zusmt-package.R)), so entry points need `R_init_zusmt`.
- CRAN cares about check *time* and compiled-object size; a large vendored solver makes both a
  standing concern.

## Before a release

This is heading for a first CRAN submission, so the `cran-extrachecks` skill applies. Stage 9 of
`roadmap.md` lists what CRAN will ask about a package bundling a third-party solver.

## CI

`.github/workflows/R-CMD-check.yaml` calls the reusable workflows in
[pedrobtz/r-actions](https://github.com/pedrobtz/r-actions) (pinned `@v1`) with `profile: auto`:
a pull request runs one Ubuntu leg and `clang23`; the weekly schedule, a dispatch and `full-ci`
run four runner legs plus three CRAN-like r-devel containers (`clang23`, `ubuntu-clang`,
`ubuntu-gcc16`), nold and nosuggests, all `--as-cran`, **failing on a WARNING**. A local
`devtools::check()` passing is not the bar; the container legs run compilers no runner has.

`.github/workflows/native-checks.yml` runs UBSan, LTO, rchk and gctorture's wide quick step
(under a 10-minute budget) on a pull request; valgrind, the ASan containers and gctorture at
step 100 run weekly and on dispatch, with one `gctorture` issue while the schedule is red.

**Every pull-request job must finish in under 10 minutes,** `full-ci` included; r-actions v1.59.0
stops one at 15. Compiling both solvers is most of every job, so the callers that take an `env`
input pass `MAKEFLAGS=-j4` (the runners have four cores; CRAN builds with its own settings). One
exception is allowed, decided by the maintainer on 2026-12-30: if `ubsan (gcc)` is still over 10
minutes after the parallel build and r-actions v1.59.0, it leaves pull requests and runs on the
schedule, on dispatch and on the release dispatch only, while `ubsan (clang)` stays on every pull
request. A release then needs a green dispatched run with the gcc leg, as for gctorture at step 100.

Two jobs leave pull requests and run on the schedule and on dispatch only. `ubsan (gcc)` was the
allowed exception: 12.9 minutes on the move's pull request (zusmt#50), so `native-checks.yml` sets
`ubsan-compilers` to `["clang"]` on a pull request and to both otherwise. The `gcc-asan` container
is the other, the remaining exception from the maintainer's temporary decision of 2026-12-30: 12.0
minutes on zusmt#50 and 12.7 with r-actions v1.60.0, so `asan-containers` is `["clang-asan"]` on a
pull request and both otherwise. `rchk` and `valgrind` were off pull requests too until r-actions
v1.60.0 (r-actions#179) let `env` reach every build; they are back, `rchk` building on four cores
and `valgrind` running three minutes of tests on a pull request (`pr-test-minutes: 3`; the schedule
and a dispatch run the whole suite). **A release needs a green dispatched `native-checks` run**,
which runs both gcc legs, valgrind's whole suite and gctorture at step 100: `gh workflow run
native-checks.yml --ref main`.

`coverage.yml` holds a write token, so it pins r-actions by commit SHA.

The workflow sets `_R_CHECK_BASHISMS_=false` because that check WARNs when `checkbashisms` is simply
missing from the runner. The `configure-scripts` job runs `checkbashisms --posix` and
`shellcheck -s sh` against every shipped shell script instead — keep new shell code POSIX and run
`shellcheck -s sh configure configure.win cleanup tools/gmp.sh` locally before pushing.

`roadmap.md` records which r-actions workflows to adopt at which stage; do not add them early.

**Re-running a workflow does not re-resolve `@v1`.** GitHub pins a reusable workflow to the SHA it
resolved when the run was *created*, so `gh run rerun` re-executes the old copy even after the
reference has moved. This cost a cycle in PR #10: a fix was merged upstream, the re-run failed
identically, and the log's echoed script was the giveaway — it was the previous version. Push a
commit (an empty one will do) to get a fresh run.

Reading a CI build log: `rcmdcheck` prints the install log only on failure. The container legs
upload a `check-<name>` artifact holding `zusmt.Rcheck/00install.out` (which contains `configure`'s
output and every compiler line); the runner legs upload only on failure. So:
`gh run download <run-id> -n check-clang23`.
