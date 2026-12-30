# zusmt roadmap

Goal: vendor
[OpenSMT](https://github.com/usi-verification-and-security/opensmt) into
an R package that installs from source on Linux, macOS and Windows with
R’s own toolchain, and expose an SMT solving API to R.

## What we are vendoring

Facts established from upstream `master` (commit `15b42c6`, version
2.9.3, Dec 2025) — re-verify when pinning a tag:

| Property | Value | Consequence for us |
|----|----|----|
| License | MIT (plus MiniSat’s MIT licence under `src/minisat`) | Compatible with our MIT; needs `LICENSE.note` + upstream files kept |
| Language | C++20 (`CMAKE_CXX_STANDARD 20`) | `CXX_STD = CXX20` in Makevars; oldest supported R/toolchain is a real risk |
| Hard deps | GMP (`find_package(GMP REQUIRED)`), Threads (pthreads) | System dependency → `configure` + `SystemRequirements`; the main portability risk |
| Build system | CMake ≥ 3.14 | Not usable at install time; we generate an explicit object list instead |
| Parser | flex `.ll` + bison `.yy`, **not** pre-generated in the repo | Must pre-generate at vendoring time and commit the output |
| Size | 97 `.cc`, 146 `.h`, ~2.4 MB under `src/` | ~90 TUs after pruning; install time and check time matter for CRAN |
| Include style | `<subdir/Header.h>` from source root, `"Sibling.h"` otherwise | A single `-I<vendor root>` is enough; no per-directory include flags |
| Prunable | `src/parallel`, `src/bin`, `test/`, `benchmark*/`, `docker/`, `scripts/` | Drops sockets/`signal.h` usage and the CLI executable |
| R-hostile code | `exit(`/`abort(` in `Simplex.cc`, `Interpret.{h,cc}`, `DimacsParser.h`, `FastRational.h`; ~36 files writing to `std::cout`/`printf` | Must be patched — `R CMD check` flags both |
| Entry API | `src/api/`: `MainSolver`, `Logic`/`ArithLogic`, `SMTConfig`, `PTRef`, `Interpret` | Bind `MainSolver`, not the SMT-LIB interpreter, for the R API |

## Stage 0 — Decide scope and fix package identity

Do this before writing any build glue; the answers change every later
stage.

- Fill in `DESCRIPTION`: Title, Description, `Authors@R` (add OpenSMT
  authors as `ctb`/`cph`).
- Decide the **API surface**: (a) SMT-LIB string in / result out via
  `Interpret`, (b) a term-building API over `Logic`/`MainSolver`, or (c)
  both. Recommendation: (a) first — smallest binding, fastest to a
  working package — then (b) once the build is stable. **(a)
  shipped; (b) deferred past 0.1.0 — see Stage 10.**
- Decide **GMP strategy**: system GMP everywhere (recommended; matches
  CRAN’s `gmp` package) vs. bundling. Bundling GMP is out of scope — it
  is LGPL and autotools-built.
- Pin the upstream version: a release tag, not `master`.

Exit: `DESCRIPTION` is real, the API decision is written into
[CLAUDE.md](https://pedrobtz.github.io/zusmt/CLAUDE.md).

## Stage 1 — Toolchain feasibility spike (no OpenSMT yet) — **done** (PR \#1)

The single highest-risk stage. Prove C++20 + GMP + pthreads builds under
`R CMD INSTALL` on every CI configuration *before* importing 90 source
files. Built:

- `tools/gmp.sh`, sourced by `configure` and `configure.win`: probes in
  order — caller’s `GMP_CFLAGS`/`GMP_LIBS`, `pkg-config`, the compiler’s
  default search path, then common prefixes (Homebrew first). Each probe
  compiles and links one program using `mpq_class` on a `std::thread`
  under a C++20 concept, so a probe passes only if all three
  requirements hold together. `gmpxx` is genuinely required, not
  belt-and-braces: OpenSMT’s `Number` *is* `mpq_class`.
- `src/toolchain.cc` —
  [`smt_toolchain()`](https://pedrobtz.github.io/zusmt/reference/smt_toolchain.md),
  reporting compiler, `__cplusplus`, GMP runtime version and a rational
  round trip. It also establishes the exception firewall Stage 5
  formalises: no object with a destructor is alive when `Rf_error()`
  longjmps.
- `SystemRequirements: GMP (>= 5.0.0), C++20`, so pak installs
  `libgmp-dev` on the Linux legs.

### What the first CI run established (PR \#1)

1.  **Windows/Rtools supplies both `libgmp` and `libgmpxx`**, on the
    compiler’s default search path — no `-I`, no `-L`, no download in
    `configure.win`. This was the question that could have stopped the
    vendoring outright, and it is answered: green.
2.  **macOS needs GMP’s headers included as *system* headers.** The leg
    failed, and not on our code: gmpxx 6.3.0 declares `operator "" _mpz`
    with a space, which clang 18+ deprecates
    (`-Wdeprecated-literal-operator`). `R CMD check` promotes
    install-time compiler output to “significant warnings”, so three
    warnings from a header we do not own failed the leg. Linux never
    sees it because `/usr/include` is already a system path; Homebrew’s
    prefix is not. `tools/gmp.sh` now converts discovered `-I<dir>` to
    `-isystem <dir>`, with a `-I` fallback. This would have been ~90x
    worse after vendoring, once every OpenSMT translation unit includes
    `gmpxx.h`.
3.  **The r-devel containers pass**: clang 23 and GCC 16 both build
    C++20 with GMP, as do ubuntu release and oldrel-1.

How GMP was actually found, per platform:

| Leg | Compiler | GMP discovered via |
|----|----|----|
| windows-latest | Rtools GCC | compiler’s default search path — Rtools ships `libgmpxx` and `libgmp` |
| macos-latest | Apple clang | Homebrew prefix, included with `-isystem` |
| ubuntu release / oldrel-1 | GCC | `libgmp-dev`, installed by pak from `SystemRequirements` |
| clang23 | `clang++-23 -stdlib=libc++` | pkg-config gmpxx 6.3.0 |
| ubuntu-clang / ubuntu-gcc16 | clang 22 / GCC 16 | system paths |

Note that `sysreqs` resolution worked from
`SystemRequirements: GMP (>= 5.0.0), C++20` alone — pak installed
`libgmp-dev` on the Linux legs with no workflow change.

**Reading the build log in CI**: `rcmdcheck` prints the install log only
on failure, so `configure`’s output is invisible on a green run. The
container legs upload a `check-*` artifact containing
`zusmt.Rcheck/00install.out`, which has it; the runner legs upload only
when they fail. For Stage 3, where compiler output is the thing being
debugged, that is where to look:
`gh run download <id> -n check-clang23`.

Exit: **met** — green on all seven legs.

### CI (adopted: [pedrobtz/r-actions](https://github.com/pedrobtz/r-actions))

`.github/workflows/R-CMD-check.yaml` calls
`r-actions/.github/workflows/r-cmd-check.yml@v1`: four runner legs plus
the three CRAN-like r-devel containers, each `--as-cran`, failing on a
WARNING. The container legs are the reason to have adopted it here — a
package compiling ~90 files of third-party C++ is exactly the case where
CRAN’s compilers differ from any GitHub runner, and that gap shows up as
someone else’s warnings in the check log.

`--as-cran` enables the bashisms test, which reports a WARNING when
`checkbashisms` is merely *absent* — so the workflow sets
`_R_CHECK_BASHISMS_=false` and a `configure-scripts` job runs the real
`checkbashisms --posix` and `shellcheck -s sh` on a machine that has
both. Suppressing the in-check test and then not testing it would be the
wrong half of that trade.

Workflows to adopt at their stage, not before:

| Workflow | Stage | Why it waits |
|----|----|----|
| `vendor.yml` | 2 | Needs `src/opensmt/` and a checksum manifest to guard |
| `vendor-upstream.yml` | 2 | Needs a pinned version for it to compare against |
| `sanitizers`, `valgrind`, `gctorture`, `rchk`, `lto` (`native-checks.yml`) | **adopted in Stage 6** | Review pointed out the inversion: this is the only sibling package with a hand-written boundary, external pointers, manual `PROTECT`/`UNPROTECT` and a finalizer, and was the only one with none of these |
| `nosuggests` and `nold` inputs to `r-cmd-check.yml` | 7 | `nosuggests` has something to catch once there are examples: the one `Suggests` is testthat, and `tests/testthat.R` calls [`library(testthat)`](https://testthat.r-lib.org) at top level |
| `coverage.yml` (`native: true`) | 7 | The gcov table answers “how much of the vendored solver do our tests reach?” |

Exit: green on macOS, Windows, ubuntu release/oldrel-1 and the three
r-devel containers.

## Stage 2 — Import the sources — **done** (PR \#2)

- Write `tools/vendor.sh` (checked in, idempotent): clone at the pinned
  tag → copy `src/` → delete `parallel/`, `bin/` → run `bison`/`flex` on
  `smt2newparser.yy` / `smt2newlexer.ll` and place the generated
  `.cc`/`.hh` next to them → write `src/opensmt/VERSION` with tag +
  commit SHA + date. flex/bison run on the *maintainer’s* machine only;
  the generated files are committed so that neither is needed at install
  time.
- Copy upstream `LICENSE` and `src/minisat/LICENSE` into `LICENSE.note`;
  list OpenSMT copyright holders in `DESCRIPTION` as `cph`.
- Keep the vendored tree byte-identical to upstream apart from Stage 4’s
  patch series.

Adopt `vendor.yml` and `vendor-upstream.yml` in the same commit: the
first fails a PR that edits a vendored file without updating the
manifest and checksums, the second opens an issue when upstream ships a
release past our pin.

What landed: **OpenSMT v2.9.2** (`34bc1b8`, 2025-06-16), 238 files under
`src/opensmt/`. v2.9.2 rather than `master` because
`vendor-upstream.yml` compares the pin against upstream’s latest
*release*, so pinning a moving branch makes that check meaningless; its
`CMakeLists.txt` asks for the same C++20, GMP and Threads that Stage 1
proved, so that result carries over.

Removed at import: `parallel/` (sockets and signals), `bin/` (the CLI
executable), and every `CMakeLists.txt` — a build description in-tree
for a build this package does not use is a trap, not documentation. The
SMT-LIB parser is generated here with bison 3.8.2 and flex 2.6.4 and
committed, because neither tool can be an install-time dependency.

Exit: **met** — `tools/vendor.sh` run twice produces byte-identical
checksums, and `tools/vendor/verify` passes against the manifest.

## Stage 3 — Build it with R’s toolchain — **done** (PR \#3, with Stage 4)

- Generate `src/Makevars` object list from the vendored tree (a `tools/`
  script emitting an explicit `OBJECTS = opensmt/api/MainSolver.o ...`).
  Explicit list, not `$(wildcard)` — that would force
  `SystemRequirements: GNU make`.
- `PKG_CPPFLAGS = -I. -Iopensmt @GMP_CFLAGS@`, `PKG_LIBS = @GMP_LIBS@`;
  `Makevars.win` mirrors it.
- Expect to fix: unused-parameter/sign-compare warning noise, missing
  `#include` under newer libstdc++, `-Wall -Wextra` diagnostics CRAN
  surfaces. Do not add `-w`; CRAN rejects flag suppression.
- Watch install time and `.so` size; if unacceptable, revisit pruning
  (interpolation, proofs, lookahead and unsat cores are candidates).

**Stages 3 and 4 turned out to be one stage.** Stage 3 alone compiles
and links, but `R CMD check --as-cran` then reports a compiled-code
WARNING for upstream’s `std::cerr`, `printf`, `rand`/`srand` and
`exit`/`abort`, and the workflow fails on a WARNING — so a Stage 3 PR
could not be green, and the two shipped together.

Two findings worth keeping:

- **The object list must come from upstream’s CMakeLists, not from
  `find`.** v2.9.2 ships `tsolvers/bvsolver/` and `logics/BVLogic.cc`
  but comments both out of its build, and they do not compile (`BVLogic`
  is left incomplete). 87 sources build, of 91 present. This also
  reverses Stage 2’s decision to delete the `CMakeLists.txt` files as “a
  trap”: they are the only authoritative statement of what upstream
  compiles, and `tools/objects.sh` now reads them.
- **R compiles the vendored tree in place**, so a build leaves `.o`
  files inside `src/opensmt/` and the checksum manifest has to exclude
  them, or `verify` fails on any built tree.

Exit: **met** — 87 sources compile, and `smoke_solve()` returns `unsat`
for `a AND NOT a` and `sat` for `a`, from R, through `MainSolver`.

## Stage 4 — Patch upstream for R hosting — **done** (PR \#3, with Stage 3)

Maintain these as a numbered patch series under `tools/patches/`,
applied by `vendor.sh`, so a version bump is re-applicable rather than
re-discovered.

- `exit()`/`abort()` → throw (`ApiException`/`InternalException` already
  exist upstream).
- `std::cout`/`printf` → `Rprintf`/`REprintf`, or route through an
  output sink the R layer controls.
- `std::cerr` diagnostics → `REprintf`.
- Check for `srand`/`rand` and RNG seeding that should defer to R, and
  for any `assert` that aborts in release builds.
- Long-running solves must remain interruptible: plan for
  `R_CheckUserInterrupt()` via OpenSMT’s stop callback (`GlobalStop`),
  never a longjmp through C++ frames.

What the rules are, in `tools/patches.sh`, each asserting it changed
something so that a bump which makes one a no-op fails loudly rather
than silently leaving a call site behind:

| Rule | Scale |
|----|----|
| `std::cout`/`std::cerr` → `zusmt::rout()`/`rerr()`, ostreams over `Rprintf`/`REprintf` | 14 + 20 files |
| `printf` → `Rprintf`; `fprintf(stderr,` → `REprintf(` | 19 + 7 files |
| `rand`/`srand` → a self-contained xorshift | 2 files |
| `exit`/`abort` → `zusmt::fatal()`, which throws | 4 call sites, individually |
| the `stdout`/`stderr` `FILE*` symbols themselves | 3 files |

The last two are per-call-site rather than blanket rewrites, because
`Interpret` has a *method* named `exit()` and 4 `fprintf` calls write to
a real file rather than the console — a blanket rule would either not
compile or send proof output to the console.

Windows took five CI round-trips, each a different assumption: no
`<sys/resource.h>`, no `suseconds_t`, a 32-bit `long`, then
`dprintf`/`asprintf` and a `size_t` signature mismatch. A sixth was a
*link* failure, not a compile one: upstream’s
`inline static thread_local mpz_class temp` compiles everywhere and
links nowhere on mingw, which emits the TLS init wrapper without COMDAT
linkage so all 28 translation units touching `FastRational` define it.
`tools/check-mingw.sh` covers both classes locally — compile by default,
`--link` to link the objects with unresolved symbols ignored purely to
find duplicate definitions. Use it after a bump, before pushing.

The portability problems CI found, all now rules in the same script:

- **Windows has no `<sys/resource.h>`.** Upstream times itself with
  `getrusage()`, so the mingw build failed at the first file including
  `Timer.h`.
  [src/r_rusage.h](https://pedrobtz.github.io/zusmt/src/r_rusage.h)
  supplies it on Windows via `clock()` — not `GetProcessTimes()`,
  because `<windows.h>` would reach 87 translation units and bring its
  `min`/`max` and `ERROR` macros with them. The two `<sys/wait.h>`
  includes were vestigial (neither file calls `fork` or `wait`) and are
  simply dropped.
- **libgmpxx is an ABI dependency, and was only needed for one
  function.** `operator<<(ostream&, mpq)` lives in the library and is
  compiled against whichever C++ standard library built it, so on a
  libc++ toolchain linking a libstdc++-built libgmpxx — CRAN’s `clang23`
  container, FreeBSD, any mixed setup — the shared object fails to load
  with an undefined symbol. It was the *only* C++ symbol we took from
  libgmpxx; everything else is plain C. Two call sites now use
  header-only `get_str()` instead, which drops the dependency rather
  than working around it.

Exit: **met** — `R CMD check --as-cran` reports no compiled-code
findings.

## Stage 5 — The R/C++ boundary — **done** (PR \#4)

- Solver handles as external pointers with finalizers;
  `R_RegisterCFinalizerEx(..., TRUE)`.
- One exception firewall macro wrapping every `.Call` entry:
  `catch (std::exception&)` → `Rf_error()`; never let an exception or a
  `longjmp` cross the other’s frames.
- `R_init_zusmt` with `R_registerRoutines` +
  `R_useDynamicSymbols(dll, FALSE)`
  (`@useDynLib zusmt, .registration = TRUE` is already in
  [R/zusmt-package.R](https://pedrobtz.github.io/zusmt/R/zusmt-package.R)).
- Keep the boundary file(s) small and in `src/` top level, separate from
  `src/opensmt/`.

How interruption works, since it was the part with no obvious answer in
v2.9.2 (`GlobalStop` is a `master` thing and does not exist at this
pin): `CoreSMTSolver::okContinue()` is the search loop’s own termination
check, and a patch rule makes it also ask
`zusmt::interrupt_requested()`. A pending interrupt therefore ends the
search exactly the way upstream’s own stop flag does — by unwinding
normally through every destructor — and `check()` returns `s_Undef`. The
boundary raises the interrupt in R *after* returning from the firewall,
which is the first point at which no C++ frame is left for the longjmp
to skip.

Detecting a pending interrupt is `R_ToplevelExec(R_CheckUserInterrupt)`,
whose longjmp lands in that fresh context rather than in our frames.
Polls are throttled to 50 ms, since `okContinue()` is called from the
innermost loop.

**That poll consumes the interrupt**, which is the non-obvious part and
was measured rather than assumed: after `raise(SIGINT)`, polling twice
reports pending once, and a subsequent `R_CheckUserInterrupt()` returns
normally instead of raising. A C-level re-delivery is therefore
impossible without touching R’s internal flag, so `solver_check()`
signals an `interrupt` condition itself, and falls back to an error when
nothing handles it. Without that, a real Ctrl-C would hand the user the
*string* `"interrupted"` — something a genuine interrupt never does.
`tests/testthat/test-interrupt.R` pins the consuming behaviour, so a
future R that stops doing it will be noticed.

Measured: 10 pigeons into 9 holes takes ~18 s to prove unsat; with an
interrupt armed three polls in, the same solve returns in under a
second.

Exit: **met** — 26 tests, covering
[`gc()`](https://rdrr.io/r/base/gc.html) survival, collection of
unreferenced handles, explicit release being idempotent rather than a
double free, foreign external pointers rejected by tag, and a C++
exception arriving as an ordinary R condition with the session still
usable.

## Stage 6 — R-facing API — **done** (PR \#5)

**Decision: SMT-LIB2 text in, R values out.** The objection to it — that
`Interpret` *prints* its answers — turned out not to bind, because
`Interpret::getMainSolver()` is public, so results are read from the
solver rather than scraped from printed output. `Interpret` keeps
`logic` and `user_declarations` protected, reached by subclassing it in
our own code rather than patching the vendored header, so nothing here
needs re-applying at the next bump.

[`smt_assert()`](https://pedrobtz.github.io/zusmt/reference/smt_assert.md)
accepts any SMT-LIB2 commands, not only assertions — `push`/`pop`,
declarations and options all work — because a front end to the solver’s
own language is more useful than a curated subset of it.

**Rationals keep their exact form.** A model value comes back as a
double carrying an `"exact"` attribute with the solver’s own rational,
since `1/3` is not representable as a double and silently rounding a
solver’s answer is the wrong default.

**Diagnostics became conditions, which took two fixes.** Semantic errors
reach the console through `notify_formatted`, so
`zusmt::begin_capture()` collects that output and turns it into an R
error. Parse errors went through `Rprintf`, which the capture cannot
see, so they leaked to the console *and* produced a contentless R error
— a patch rule now routes them through `zusmt::rerr()`.

**A memory-safety bug found in review, and what it took to see it.** The
model reader collected values in a `std::vector<SEXP>`, which R’s
collector cannot see, leaving every element unprotected from the moment
it was stored until the list was built. The fix allocates the list first
and stores each value straight into it.

Worth recording how it behaved, because it shaped the test: under
`gctorture2(1)` with three declarations it produced *correct results* —
the freed nodes had not been reused yet. With sixty, the list came back
holding a `CHARSXP` (“cannot have attributes on a CHARSXP”), which is
collected memory handed back as a value. A latent use-after-free that a
small test cannot see is exactly the argument for `rchk`, which names it
statically rather than waiting for the allocation pattern that exposes
it.

Exit: **met** — 29 API tests, including `push`/`pop`, exact rationals,
arity \> 0 omitted from models, both error paths, and the 60-declaration
regression under `gctorture`.

## Stage 7 — Tests and memory hygiene — **done** (PR \#6)

- `testthat` unit tests per logic (QF_UF, QF_LRA, QF_LIA, QF_AX), plus
  error paths and interrupts.
- Regression corpus of small SMT-LIB files under `inst/` (keep the
  package tarball small).
- ~~**Re-enable the `sanitizers` leg**~~ — **done**, by the trial in PR
  \#10. It was parked because `r-actions`’ `sanitizers.yml` set
  `CC`/`CXX` to clang but not `CXX20`, so a C++20 package compiled with
  R’s configured g++ while carrying clang-only link flags. Fixed
  upstream, and then the same mistake turned up twice more in the
  container job (r-actions#40, \#41): flags appended to `CXXFLAGS` never
  reach a package that declares a standard. UBSan covers ground valgrind
  does not — signed overflow, misaligned pointers, invalid casts — and
  this package has already shipped one memory bug to review, so it is
  worth having back.
- `valgrind`, `gctorture`, `rchk` and `lto` already run via
  `native-checks.yml` (adopted in Stage 6).
- Guard check time: keep examples and tests fast; CRAN’s limit is the
  practical constraint.

**The gap worth naming: eight logics were advertised, three were
tested.** `check_logic_supported()` and
[`?smt_solver`](https://pedrobtz.github.io/zusmt/reference/smt_solver.md)
both listed eight, and nothing checked that five of them solved anything
— an accepted logic name and a working one are different claims. All
eight are now exercised with a sat *and* an unsat problem each, and a
second test asserts that the probe list equals the documented list, so
adding a ninth logic without evidence fails.

**The corpus is self-describing.** Each file in `inst/smt2/` carries
`; logic:` and `; expect:` headers, so a regression case is one new file
and no edit to the test — and a file with a missing or malformed header
fails rather than being silently skipped. The cases are chosen to
exercise different machinery: congruence closure, an integer-only
infeasibility (`2x = 3`, which is sat in QF_LRA), a difference-logic
negative cycle, array store/select, and a UF/arithmetic combination.

**One source of truth for the logics.** The first version of the
list-agreement test compared two hand-written vectors *in the same
file*, which could never fail: the list existed in five places (the C++
chain, the Rd, the probes, the test’s copy, the corpus header check). It
is now one array in `src/solver.cc`, read by
[`smt_logics()`](https://pedrobtz.github.io/zusmt/reference/smt_logics.md),
with everything else derived. Verified by adding a ninth logic to the
array and watching the suite go red.

**Check flavours**: `nosuggests` and `nold` are on. The first needed a
fix to `tests/testthat.R` — testthat is the only `Suggests`, and the
standard scaffold calls
[`library(testthat)`](https://testthat.r-lib.org) at top level, which
errors on precisely that flavour.

Exit: **met** — 117 tests; `valgrind`, `gctorture`, `rchk` and `lto`
green in CI; coverage reporting both R and native. The `sanitizers` leg
was parked on the `r-actions` `CXX20` fix — the one part of this stage
that could not be finished from this repository — and PR \#10 unparked
it.

## Stage 8 — Documentation — **done** (PR \#7)

Every example in the README and the vignette was run before it was
written down; the outputs are what the package actually printed, not
what it ought to print. The vignette executes at build time, so a change
that breaks an example breaks the build rather than leaving a document
quietly claiming something false.

- README: installation, a scheduling problem, exact rationals, the
  logics, and what is bundled.
- [`vignette("zusmt")`](https://pedrobtz.github.io/zusmt/articles/zusmt.md):
  what an SMT solver is for, sat and unsat, why `2x = 3` differs between
  `QF_LIA` and `QF_LRA`, uninterpreted functions, arrays, `push`/`pop`,
  and errors as conditions.
- `_pkgdown.yml` reference index —
  [`pkgdown::check_pkgdown()`](https://pkgdown.r-lib.org/reference/check_pkgdown.html)
  clean.
- `.github/CONTRIBUTING.md`: how to bump the bundled solver, why the
  patches exist, and the Windows check that six CI round trips paid for.

Exit: **met** — check clean with no notes, tarball 496K with the
vignette.

## Stage 9 — v0.1.0 readiness — **done** (PR \#8)

- **Re-enable the `nosuggests` leg**
  (`.github/workflows/R-CMD-check.yaml`). Off since Stage 8, and it is
  the leg rather than the package: CRAN builds the tarball once with
  Suggests present and runs the noSuggests check against it, so the
  vignettes are already built, whereas the r-actions job builds inside
  the container and dies on `vignette builder 'knitr' not found`.
  Waiting on `--no-build-vignettes` in that job’s `build_args`, which is
  currently hardcoded.
- Run the `cran-extrachecks` skill.
- **Installed size is ~45 MB**, almost all `libs/`. That is an INFO in
  the r-hub container and a NOTE on CRAN, where anything over 5 MB draws
  a comment. Defensible for a bundled SMT solver, but the explanation
  belongs in `cran-comments.md` before a reviewer asks, not after.
- Verify: `SystemRequirements` accurate, `LICENSE.note` present,
  copyright holders credited, install time and tarball size acceptable,
  no compiler warnings on CRAN’s flavours, `--as-cran` clean including
  the “libs size” note.
- Expect a reviewer question about the bundled third-party sources;
  `cran-comments.md` answers it before it is asked — provenance,
  licensing, and what the patches do and why.

What the `cran-extrachecks` pass changed:

- **`[cph]` was missing from the maintainer.** OpenSMT’s authors carried
  it, the person submitting the package did not.
- **The Description was two sentences and cited nothing.** CRAN asks for
  three or four and for method references where they exist. It now cites
  the OpenSMT paper — verified by resolving the DOI against Crossref
  rather than written from memory, which is the same failure mode as the
  fabricated maintainer name in Stage 1.
- **The README told people to install from GitHub**, which is the wrong
  first instruction for a package on CRAN.
- `print.zusmt_solver` had `@export` and no documentation;
  `cran-comments.md` needed build-ignoring.

**Both CI gaps are now closed** — they were the two jobs neither fixable
from this repository nor safe to drop, and PR \#10 resolved them by
fixing `r-actions` and proving it end to end:

1.  `sanitizers` — running. Needed `CXX17`/`CXX20` and their `*FLAGS`
    upstream, then r-actions#40/#41 for the container job. The
    `gcc-asan` image also adds `-fsanitize=bounds-strict`, which is
    outside the `undefined` group CRAN runs and instruments the
    `T data[0]` idiom MiniSat allocates clauses with;
    `native-checks.yml` passes
    `gcc-ubsan-flags: -fno-sanitize=bounds-strict` to restore CRAN’s
    flavour, and the comment there carries the measurements.
2.  `nosuggests` — running. Needed `--no-build-vignettes` in
    `build_args` *and* `--ignore-vignettes` in the check args: without
    the second, a package declaring `VignetteBuilder` fails on the
    `inst/doc` that the first deliberately did not build.

## Stage 10 — A term-building API — **deferred past 0.1.0**

Stage 0 offered two API surfaces and recommended taking them in order:
(a) SMT-LIB text in, results out, then “(b) once the build is stable”.
The build has been stable for a while. (b) is deliberately not in 0.1.0,
and this stage exists so that is a decision on the record rather than an
omission someone rediscovers.

What (b) would be: building terms from R against `Logic`/`MainSolver` —
`smt_int("x")`, `smt_gt(x, 5)` and so on — instead of composing SMT-LIB
strings. The argument for it is real. Constructing SMT-LIB by
[`paste()`](https://rdrr.io/r/base/paste.html) makes the caller
responsible for quoting and for escaping symbols, and nothing checks a
malformed term until the parser rejects it.

Why it waits:

- It is a much wider C++ surface than everything in stages 5–9 put
  together, and every term type has to survive the same review the
  current boundary got. `PTRef` is an index into the logic’s term table,
  so an R-side term handle outlives nothing safely on its own — it is
  only meaningful paired with the solver that made it, and that is a
  lifetime problem the external-pointer pattern here does not yet solve.
- It does not replace (a). The text API is how SMT-LIB is written, read
  and shared, and the corpus in `inst/smt2/` is text. (b) is an
  addition, so nothing in 0.1.0 becomes wrong.
- 0.1.0 is going to CRAN. A first submission that bundles a solver is
  already asking a reviewer for a lot.

Nothing in the current design forecloses it: `RInterpret` already
exposes `theLogic()`, which is the entry point (b) would build on.

## v0.2.0 — SAT joins (from `zusat`)

**Issue.** [v0.2.0 (#41)](https://github.com/pedrobtz/zusmt/issues/41).
The design is
[merge-zusat-zusmt.md](https://github.com/pedrobtz/packages/blob/main/rfcs/plans/merge-zusat-zusmt.md)
in `pedrobtz/packages` (#308, answers in \#310), with its
[plan](https://github.com/pedrobtz/packages/blob/main/rfcs/plans/merge-zusat-zusmt-plan.md).
This section orders that design into stages and does not restate it;
where the two disagree, the design wins.

**What joins.** `zusat` 0.1.0, the Boolean satisfiability package over
CaDiCaL `rel-3.0.1`, released on r-universe from `72d4e31` (tagged
`v0.1.0` in `pedrobtz/zusat`). Its 31 exports (`sat_*`,
[`read_dimacs()`](https://pedrobtz.github.io/zusmt/reference/read_dimacs.md),
[`write_dimacs()`](https://pedrobtz.github.io/zusmt/reference/write_dimacs.md)),
its tests and CaDiCaL’s regression corpus come with their history.
CaDiCaL is built into the same shared object as OpenSMT. `zusmt` 0.1.0
is tagged `v0.1.0` at `7382de4`, and \#18 closed as released on
r-universe. The portfolio wants it because CRAN takes two new packages
per maintainer in 30 days, and satisfiability modulo theories includes
Boolean satisfiability, so `zusmt` is the wider name.

**Decisions.** Settled by the maintainer on 2026-12-30, from the
design’s open questions:

1.  `sat_*` stays a set of functions of its own, not a mode of
    [`smt_solver()`](https://pedrobtz.github.io/zusmt/reference/smt_solver.md).
    The two APIs share no input format, result type or extra, and no
    export is renamed.
2.  GMP, pthreads and C++20 are accepted for `zusat`’s users. Binary
    users notice nothing; source installs need what `zusmt`’s already
    do.
3.  Both vendored trees move to `src/vendor/` with one
    `src/vendor/PROVENANCE`, in Stage S6, after the move. The
    substitution scripts are kept (moved to `tools/patches/`) rather
    than rewritten as `.patch` files, and the exception is recorded in
    `CLAUDE.md`. Until then CaDiCaL stays in `src/cadical/` beside
    `src/opensmt/`.
4.  `ubsan (gcc)` may leave pull requests (schedule, dispatch and
    release dispatch only) if it is still over 10 minutes after parallel
    builds and r-actions v1.59.0. `ubsan (clang)` stays on every pull
    request. Stage S2 measures it and records the outcome in
    `CLAUDE.md`.

The design’s own calls stand unless a stage records otherwise: target
0.2.0 from `0.1.0.9000`; S3 classes `zusmt_sat_solver`,
`zusmt_sat_solution` and `zusmt_sat_solutions`, none inheriting from
`zusmt_solver`; `zusat`’s bare
[`stop()`](https://rdrr.io/r/base/stop.html) errors stay unclassed until
after 0.2.0 (`zusat#25` R9); moved R and test files take a `sat-`
prefix; the `.Call` names, the C prefix and the `ZUSAT_*` macros stay.

**The symbol clash, settled.** Both trees built into one shared object
link with no clash. Every vendored name is namespaced already
(`CaDiCaL::`, `opensmt::`, OpenSMT’s MiniSat core included), and the C
symbols carry prefixes (`ccadical_`, `kitten_`, `osmt_yy`). The
definitions the two trees share are libc++ or libstdc++ template
instantiations, which the linker may merge. No translation unit includes
headers of both solvers, and of `zusat`‘s eight `-D` flags only `NDEBUG`
appears in OpenSMT. Two build changes are needed, and neither touches
OpenSMT: `-Icadical` goes (`zusat_options.cpp` includes
`cadical/internal.hpp`), and a patch rule adds `#include <tuple>` to
`vivify.cpp`, which libstdc++ 12 stops providing transitively at C++20.
Hidden visibility (`$(C_VISIBILITY)`, `$(CXX_VISIBILITY)`) leaves
`R_init_zusmt` as the only exported symbol of the package’s or the
solvers’, and `test-abi.R` holds it there.

**CI budget.** Every pull-request job of the merged package must finish
in under 10 minutes, `full-ci` included. The figures below are minutes.
“Today” was measured before the merge, and the estimates are measured
again in Stage S2, which records what it found here.

| Pull-request job | `zusmt` today | `zusat` today | Merged, as is (estimate) | Merged, `-j4` and r-actions v1.59 (estimate) | Merged, measured (S2) |
|----|---:|---:|---:|---:|---:|
| `R-CMD-check / ubuntu-latest (release)` | 8.7 | 3.7 | 11.5 | 6 | 5.0 |
| `R-CMD-check / clang23` | 9.8 | 4.6 | 12 | 7 to 8 | 7.4 |
| `sanitizers / ubsan (gcc)` | 19.8 | — | 26 | 11 to 12 | 12.9: decision 4 applies |
| `sanitizers / ubsan (clang)` | 11.8 | — | 15.5 | 7 | 5.7 |
| `lto / lto` | 6.7 | — | 9.5 | 9.5 (no `env` input) | 11.2 |
| `rchk / rchk` | 5.5 | 4.2 | 8.5 | 8.5 (no `env` input) | 14.2 |
| `gctorture / gctorture` (quick) | 2.8 | 9.3 (step 100) | 5 | 5 | 2.8 (failed at `test-abi.R`) |
| `coverage / native` | 3.9 | — | 5.5 | 5.5 | 5.8 |
| `R-CMD-check / windows-latest` (`full-ci`) | 10.5 | 4.3 | 13.5 | 7 | 10.3 |
| `sanitizers / asan (gcc-asan)` (`full-ci`) | 18.1 | — | — | — | 15.1: stopped, install 13 on one core |
| `sanitizers / asan (clang-asan)` (`full-ci`) | 11.2 | — | — | — | 15.1: stopped, install 10 on one core |
| `valgrind / valgrind` (`full-ci`) | 8.8 | — | — | — | 13.8 |

The levers, in order: `MAKEFLAGS=-j4` through the `env` input of
`r-cmd-check.yml`, `sanitizers.yml`, `gctorture.yml` and (since v1.59.0)
`coverage.yml`; r-actions v1.59.0’s single UBSan build and pull-request
budgets; and only then decision 4. `lto.yml` and `rchk.yml` have no
`env` input yet (r-actions#179).

Measured on the move’s first run, zusmt#50 (native-checks run
52769449547, R-CMD-check run 52769449577). “Today” for the ASan and
valgrind rows is the dispatch on `main` just before it (run
52765505335), which has no pull-request budget. The ASan containers
install the package before `env` applies, so they built on one core;
their caller now sets `MAKEFLAGS` through `pre-install`. `lto`, `rchk`,
valgrind and Windows are over 10 minutes with no lever left in this
repository’s callers, which is for the maintainer to decide.

**Stages.**

| Stage | CI | Issue | Pull request | Done |
|----|----|----|----|----|
| [S1 — Design](#stage-s1--design) | quick | [\#42](https://github.com/pedrobtz/zusmt/issues/42) | [\#49](https://github.com/pedrobtz/zusmt/pull/49) | 2026-12-30 |
| [S2 — Move](#stage-s2--move) | full | [\#43](https://github.com/pedrobtz/zusmt/issues/43) | [\#50](https://github.com/pedrobtz/zusmt/pull/50) | 2026-12-30 |
| [S3 — Names](#stage-s3--names) | quick | [\#44](https://github.com/pedrobtz/zusmt/issues/44) | [\#53](https://github.com/pedrobtz/zusmt/pull/53) | 2026-12-30 |
| [S4 — Assurance and issues](#stage-s4--assurance-and-issues) | quick | [\#45](https://github.com/pedrobtz/zusmt/issues/45) | [\#90](https://github.com/pedrobtz/zusmt/pull/90) | 2026-12-30 |
| [S5 — Retire `zusat`](#stage-s5--retire-zusat) | none | [\#46](https://github.com/pedrobtz/zusmt/issues/46) | [zusat#31](https://github.com/pedrobtz/zusat/pull/31) | 2026-12-30 |
| [S6 — Vendored layout](#stage-s6--vendored-layout) | quick, then full | [\#47](https://github.com/pedrobtz/zusmt/issues/47) | [\#91](https://github.com/pedrobtz/zusmt/pull/91), [\#92](https://github.com/pedrobtz/zusmt/pull/92) | 2026-12-30 |
| [S7 — Review](#stage-s7--review) | full | [\#48](https://github.com/pedrobtz/zusmt/issues/48) |  |  |

### Stage S1 — Design

**Issue.** [\#42](https://github.com/pedrobtz/zusmt/issues/42). **CI.**
`quick`.

This section, and the SAT half of
[CLAUDE.md](https://pedrobtz.github.io/zusmt/CLAUDE.md): the `-D` flags
and why each exists, `ZUSAT_MAX_VAR`, the handle tag, the proof writer,
the CaDiCaL vendoring commands, and the rule for `ubsan (gcc)`.

Exit: the stage issues exist under \#41, labelled `stage`, and this
table links each one.

### Stage S2 — Move

**Issue.** [\#43](https://github.com/pedrobtz/zusmt/issues/43). **CI.**
`full`: a second vendored tree, a joined `Makevars.in`, and what the
shared object exports.

`zusat`’s history rewritten with `git filter-repo` to the design’s paths
(step 2 of “How the merge goes”), its bare `#N` turned into `zusat#N`,
and merged with `--allow-unrelated-histories`. The version goes to
`0.1.0.9000`. The joined files are `init.cc`, `Makevars.in` (with a
`-lpsapi` placeholder only `configure.win` fills), `DESCRIPTION`,
`NEWS.md`, `inst/COPYRIGHTS`, `LICENSE.note`, `.Rbuildignore`,
`_pkgdown.yml`, `inst/WORDLIST` and the workflows. CaDiCaL’s vendoring
files move to `tools/vendor/cadical/`. No change in behaviour: the tests
change only `zusat` to `zusmt` in
[`library()`](https://rdrr.io/r/base/library.html), `zusat::`,
`package =` and
[`asNamespace()`](https://rdrr.io/r/base/ns-internal.html).

**Pre-flight (design decision 11), 2026-12-30.** UBSan (clang and gcc),
ASan (clang and gcc) and LTO were green on `zusat` as it was. Valgrind
found 45,531 uninitialised reads in `External::internalize`: CaDiCaL
3.0.1’s `Flags ()` leaves two bits unset, one beside `status`. That was
fixed on `zusat`’s `main` before the move by a patch rule (zusat#30,
valgrind then clean), and the move brings it. The `<tuple>` rule sits
beside it in the same script.

New tests: a handle of each kind refused by the other’s functions, and
`test-abi.R`, which asserts that the shared object exports only
`R_init_zusmt`.

Exit:

- Expectations and skips per test file equal the sum of the two packages
  before (CRAN mode on macOS: 676 and 384 expectations, 3 and 3 skips),
  plus the new tests.
- `nm` on the shared object shows `R_init_zusmt` and no `CaDiCaL::`,
  `opensmt::`, `ccadical_`, `kitten_` or `osmt_yy` symbol, and
  `test-abi.R` checks the same on every leg.
- `devtools::check()` gives 0 errors and 0 warnings, and no note but the
  installed size.
- The full profile is green, and every job is under 10 minutes or the
  decision 4 exception is recorded in `CLAUDE.md`. The measured column
  above is filled in.
- `tools/vendor/cadical/verify` passes, and a second run of
  `tools/vendor-cadical.sh` leaves `git status` clean.

### Stage S3 — Names

**Issue.** [\#44](https://github.com/pedrobtz/zusmt/issues/44). **CI.**
`quick`.

`zusat_solver`, `zusat_solution` and `zusat_solutions` become
`zusmt_sat_solver`, `zusmt_sat_solution` and `zusmt_sat_solutions`, with
their methods, help topics, snapshots, the article and `_pkgdown.yml`.
Messages that name `zusat` (“not a zusat solver handle”) are reworded.
`NEWS.md` says the classes were renamed.

Exit: no exported class or message names `zusat`;
`inherits(sat_solver(), "zusmt_solver")` is `FALSE` and
`smt_check(sat_solver())` fails, both tested.

Done in [\#53](https://github.com/pedrobtz/zusmt/pull/53). The external
pointer’s tag became `zusmt_sat_solver` as well, though no user sees it
*(my call, so one name means one thing)*. The native routines keep their
`zusat_*` names: they are internal, and `test-abi.R` shows none is
exported.

### Stage S4 — Assurance and issues

**Issue.** [\#45](https://github.com/pedrobtz/zusmt/issues/45). **CI.**
`quick`.

`pkg-assurance` on the merged package: `.agents/assurance.md` with kinds
`compiled`, `untrusted-input`, `spec`, `lifecycle` and `emits`, its
tables for both halves, and `assurance.yml`. Each gap is filed as an
issue, under \#41 only if it blocks the release. `zusat#24` and
`zusat#25` are transferred and labelled `from:zusat`. `zusat#25`’s own
items are copied into \#31, R3 is ticked there, and `zusat#25` is closed
as its duplicate. `zusat#10` closes as done by S1, and `zusat#12` closes
as released and merged into \#41.

Exit: `assurance.yml` green; every open `zusat` issue transferred or
closed.

Done in [\#90](https://github.com/pedrobtz/zusmt/pull/90). The inventory
found 34 items: four required checks missing (#56 to \#59), six bugs
(#60 to \#65) and 24 tests to write (#66 to \#89), all labelled and none
under \#41 *(the maintainer decides which bugs block 0.2.0)*. zusat#24
and zusat#25 are \#54 and \#55; \#55 is folded into \#31 and closed.

### Stage S5 — Retire `zusat`

**Issue.** [\#46](https://github.com/pedrobtz/zusmt/issues/46). **CI.**
none (no pull request here).

`zusat`’s readme points here, through a pull request to its `main`. Its
r-universe entry is removed once this package’s build with `sat_*` is
green there, and the repository is archived, not deleted. Its First
releases card closes, pointing at \#41.

Exit: `pedrobtz/zusat` archived; r-universe builds no `zusat`.

Done 2026-12-30: - the readme now points here (zusat#31); -
`pedrobtz/zusat` is archived; - its entry is gone from `packages.json`
(pedrobtz/pedrobtz.r-universe.dev#34), after r-universe’s build of this
package at 1e1472e, with `sat_*`, was green on all 15 configurations; -
its card is `done`, because its issue (zusat#12) is closed with a
pointer to \#41.

### Stage S6 — Vendored layout

**Issue.** [\#47](https://github.com/pedrobtz/zusmt/issues/47). **CI.**
`quick` for the layout, then `full` for the CaDiCaL bump.

Both trees go under `src/vendor/`, with `src/vendor/PROVENANCE` and the
substitution scripts in `tools/patches/`, as decision 3 says, along with
the `objects.sh` and `objects.mk` paths, `vendor.yml`’s `vendor-dir`s
and `cleanup`. Then CaDiCaL `rel-3.1.1` (`zusat#24`, transferred) is
re-vendored, and the `<tuple>` rule goes if upstream’s include makes it
match nothing.

Exit: both `verify` scripts pass; the bump’s full run is green.

The layout landed in
[\#91](https://github.com/pedrobtz/zusmt/pull/91): - Both trees were
re-vendored at their pinned refs. OpenSMT’s 265 files are byte-identical
and only renamed. CaDiCaL’s generated header and object list name the
new paths. - The scripts are `tools/patches/opensmt.sh` and
`tools/patches/cadical.sh` *(my call on the names)*. -
`tools/provenance.sh` writes `src/vendor/PROVENANCE`, and both verify
scripts check it. - `CLAUDE.md` records the exception to the native-code
rule.

The bump is [\#92](https://github.com/pedrobtz/zusmt/pull/92), CaDiCaL
`rel-3.1.1` (commit `601d873`): - Upstream now initialises every `Flags`
bit and includes `<tuple>` in `vivify.cpp`, so both of those rules
refused to run, as designed, and are gone. - Two new rules: - one ends
`citten.c`, which is new in 3.1.1, with a newline, because clang’s
`-pedantic` reported it as `-Wnewline-eof`; - one adds `<time.h>` to
`resources.cpp`, whose new `clock_gettime` path failed to compile under
libc++ in the `clang23` leg. - A third new rule fixes `walk.hpp`‘s
8-byte `ClauseOrBinary` on 64-bit Windows, where its `static_assert`
failed on the Windows leg. Upstream tests `ULONG_MAX` (32 bits on LLP64)
for the pointer width, and MinGW lays bit-fields out as MSVC does. The
rule tests `UINTPTR_MAX` and gives each `binary` bit its neighbours’
type. The MinGW cross-compiler then compiled every CaDiCaL source with
no error. - `kitten` is now `citten`, and there are four new sources
(`ddfw.cpp`, `extprop.cpp`, `exttoint.cpp`, `ipasir2.cpp`). - Emil
Landbeck joins CaDiCaL’s copyright holders and `Authors@R`.

### Stage S7 — Review

**Issue.** [\#48](https://github.com/pedrobtz/zusmt/issues/48). **CI.**
`full`.

`pkg-critical-review` on the diff since `v0.1.0`, with its blocking and
required findings fixed. Then `Version: 0.2.0` and the `NEWS.md`
heading, a pull request with `full-ci`, and a dispatched full run on the
release commit, with `ubsan (gcc)` if decision 4 took it off pull
requests. r-universe serves 0.2.0.

Exit: as the issue’s two boxes say.

## Standing concerns

- **Version bumps**: `vendor.sh` + patch series is the whole maintenance
  story. If a patch stops applying, that is the signal upstream changed
  something we depend on. Patch rule 12 is the one to watch: it fixes an
  upstream crash (`:produce-unsat-cores` set after initialization), so a
  bump whose re-vendor fails on it probably means upstream fixed it too,
  and the rule can go.
- **C++20 on oldrel**: if oldrel-1 ever fails to compile the vendored
  tree, the choice is dropping the platform from the matrix or
  `Requires: R (>= x.y)`, not downgrading upstream.
- **Windows GMP** is the most likely blocker; Stage 1 exists to find it
  early.
