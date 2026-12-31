## Submission

This is a first submission. zusmt bundles two solvers, OpenSMT for
satisfiability modulo theories and CaDiCaL for Boolean satisfiability, so
that R users can solve either kind of problem without installing a solver
binary. Version 0.2.0 is the first version offered to CRAN: 0.1.0 was
published on r-universe only, and 0.2.0 adds the Boolean satisfiability
functions of the former `zusat` package (never on CRAN either) and the fixes
from a review of both halves.

## R CMD check results

0 errors | 0 warnings | 1 note

* This is a new submission.

`R CMD check` also reports the installed size, as INFO, on the Linux
builders: 94Mb on Ubuntu with R release, of which 93Mb is `libs/`. Nearly
all of that is the DWARF debug information that `-g` in R's default
`CXXFLAGS` puts into the shared object, over 87 translation units of
template-heavy C++ from OpenSMT and 94 from CaDiCaL. The same sources
install at 4.4Mb on macOS and 5.7Mb on Windows, and the source package is
1.2Mb. GMP is linked dynamically (`-lgmpxx -lgmp`), so it adds nothing.

We have deliberately not stripped the library or overridden the compiler
flags: the flags belong to the builder, and a package that discards debug
information is harder to debug when it fails on a platform we cannot test.

## Bundled third-party sources

`src/vendor/opensmt/` contains OpenSMT v2.9.2 (commit 34bc1b8), which is MIT
licensed, as is this package. The bundled copyright notices, OpenSMT's and
those of the MiniSat code inside it, are in `src/vendor/opensmt/LICENSE` and `src/vendor/opensmt/minisat/LICENSE`, reproduced in `inst/COPYRIGHTS`, and
the OpenSMT authors are credited in `Authors@R` as contributors and
copyright holders.

`src/vendor/cadical/` contains the CaDiCaL SAT solver 3.1.1 (commit
`601d873`), by Armin Biere and colleagues, which is MIT licensed. Its
licence is in `src/vendor/cadical/LICENSE` and `inst/COPYRIGHTS`, its seven
copyright holders are credited in `Authors@R`, and `inst/COPYRIGHTS` records
both bundled trees. It is bundled because there is no CaDiCaL system package
on the platforms CRAN builds for.

Both imports are scripted (`tools/vendor.sh`, `tools/vendor-cadical.sh`),
and `src/vendor/PROVENANCE` records each tree's upstream, tag, commit and
patch script. The patches are mechanical rewrites, applied by
`tools/patches/opensmt.sh` and `tools/patches/cadical.sh`, so that the
solvers behave as libraries inside R rather than as command-line programs:

* console output goes through `Rprintf`/`REprintf` rather than to `stdout`
  or `stderr` directly;
* `exit()` and `abort()` become C++ exceptions or `Rf_error()`, which the
  package's entry points turn into R conditions;
* OpenSMT's use of the system random number generator is replaced by a
  self-contained one, so the package does not touch R's RNG stream;
* the search loops also ask whether R has a pending interrupt, so a long
  solve can be interrupted;
* no subprocess call is compiled: CaDiCaL's reader for compressed files
  no longer calls `popen()`, and OpenSMT's macOS memory report no longer
  runs `ps`;
* the recursive functions in OpenSMT that deep input reaches are made
  iterative or guarded against the C stack, so deep input is an R error
  rather than a crash;
* portability fixes for Windows (LLP64, missing POSIX headers) and for
  `-Wpedantic`, and one accessor added to CaDiCaL's C API so that the
  package can number LRAT proofs as the CNF does.

Each rewrite asserts that it matched what it expected, so a future upstream
version in which a call site has moved fails the re-import rather than
silently leaving the old behaviour in place. The two solvers share one
shared object with hidden visibility, which exports only `R_init_zusmt`.

## Method references

The bundled SMT solver is described in the reference given in
`Description`. There is no separate publication describing this R
interface.

## Test environments

Checked with `--as-cran` by the package's GitHub Actions CI:

* macOS, Windows and Ubuntu with R release; Ubuntu with R oldrel-1; Windows
  with R devel
* the R-hub containers matching CRAN's r-devel flavours: `clang23`,
  `ubuntu-clang` and `ubuntu-gcc16`
* `nold` (R built `--disable-long-double`) and `nosuggests`

The compiled code is also checked under AddressSanitizer and
UndefinedBehaviorSanitizer (clang and GCC), valgrind, `gctorture`, rchk and
link-time optimisation.

## Reverse dependencies

None: the package is not yet on CRAN.
