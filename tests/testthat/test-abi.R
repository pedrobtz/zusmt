# The merged shared object holds both bundled solvers, OpenSMT and CaDiCaL,
# built with hidden visibility (src/Makevars.in), so it exports R_init_zusmt
# and nothing else of the package's or the solvers'. An exported vendored name
# (CaDiCaL::, opensmt::, ccadical_, kitten_, osmt_yy) could be bound by
# another package's object that happens to define the same symbol.

test_that("the shared object exports only R_init_zusmt of its own", {
  skip_on_cran()
  skip_on_os("windows")
  # covr links the gcov runtime into the shared object, which exports its own
  # symbols.
  skip_if(nzchar(Sys.getenv("R_COVR")), "coverage build")
  skip_if(!nzchar(Sys.which("nm")), "nm not available")
  path <- getLoadedDLLs()[["zusmt"]][["path"]]
  syms <- exported_symbols(path)
  skip_if(is.null(syms))
  # A coverage build links an instrumentation runtime (libgcov, LLVM's
  # profile runtime) that exports symbols of its own; that is not the shared
  # object CRAN builds, and every R-CMD-check leg runs this test on one that
  # is.
  skip_if(any(grepl("gcov|llvm_prf|llvm_profile", syms)), "instrumented build")
  expect_true("R_init_zusmt" %in% syms)
  expect_identical(syms[!is_std_symbol(syms)], "R_init_zusmt")
})

test_that("is_std_symbol() keeps out the package's and the solvers' names", {
  # The filter above must not turn a leaked vendored symbol into a pass.
  std <- c("_ZNSt6vectorIiSaIiEE9push_backERKi", "_ZTISt9exception",
           "_ZTSNSt3__112basic_stringIcEE", "_ZNKSt3__16locale4nameEv",
           "_ZN9__gnu_cxx17__normal_iteratorIPiE", "_ZGVZNSt6localeC1EvE1x",
           "_ZNKRSt13move_iteratorIPiE4baseEv", "_ZNRSt8optionalIiE5valueEv",
           "_ZnwmPv", "_ZnajPv", "_ZdlPvS_", "_ZdaPvS_")
  ours <- c("R_init_zusmt", "_ZN7CaDiCaL6Solver5solveEv",
            "_ZN7opensmt4Logic6mkTermEv", "ccadical_solve", "kitten_init",
            "osmt_yyparse", "zusat_solve", "_ZTIN7CaDiCaL6SolverE",
            "_ZNKR7CaDiCaL6Solver5stateEv", "_Znwm", "_ZdlPv", "_ZdlPvm")
  expect_true(all(is_std_symbol(std)))
  expect_false(any(is_std_symbol(ours)))
})

test_that("the shared object calls nothing that starts a process", {
  skip_on_cran()
  skip_on_os("windows")
  skip_if(!nzchar(Sys.which("nm")), "nm not available")
  path <- getLoadedDLLs()[["zusmt"]][["path"]]
  syms <- undefined_symbols(path)
  skip_if(is.null(syms))
  # A guard that found nothing to read would pass vacuously.
  expect_true("Rf_error" %in% syms)
  expect_identical(syms[is_subprocess_symbol(syms)], character())
})

test_that("is_subprocess_symbol() names the calls and not their look-alikes", {
  expect_true(all(is_subprocess_symbol(
    c("popen", "pclose", "_popen", "system", "fork", "execvp", "posix_spawn")
  )))
  expect_false(any(is_subprocess_symbol(
    c("Rf_error", "fopen", "fclose", "_ZNSt3__120__throw_system_errorEiPKc",
      "__cxa_throw", "fdopen", "exit")
  )))
})
