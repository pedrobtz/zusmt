# Inputs of an exact nesting depth, for the nesting cap and the C stack guard
# (#93). Depth counts parentheses, as check_nesting() in src/solver.cc does.

# (set-info :zusmt-depth ((...(a)...))) nests exactly `depth` levels: the
# command is one, the s-expression the rest. Reaches ConfValue, which rule 18
# guards, and nothing that changes the assertions.
nested_info <- function(depth) {
  inner <- depth - 1L
  paste0("(set-info :zusmt-depth ", strrep("(", inner), "a", strrep(")", inner), ")")
}

# (assert (not (not ... p))) nesting exactly `depth` levels, over a declared
# Boolean `p`. The term builder folds double negations, so the term is small
# however deep the text: what is deep is the parse.
nested_not <- function(depth) {
  inner <- depth - 1L
  paste0("(assert ", strrep("(not ", inner), "p", strrep(")", inner), ")")
}

# A term `n` levels deep from text three levels deep: g_i is (f g_(i-1)), and
# the named assertions A and B contradict each other over g_n. No textual cap
# can see the depth; printing the term (an unsat core) walks all of it.
define_fun_chain <- function(n) {
  paste(
    c(
      "(declare-sort U 0) (declare-fun f (U) U) (declare-const a U)",
      "(define-fun g0 () U a)",
      sprintf("(define-fun g%d () U (f g%d))", seq_len(n), seq_len(n) - 1L),
      sprintf("(assert (! (= a g%d) :named A))", n),
      sprintf("(assert (! (distinct a g%d) :named B))", n)
    ),
    collapse = "\n"
  )
}

# Runs `code` (lines of R) in a child Rscript whose C stack is limited to
# `stack_kb` by `ulimit -s`, with this package loaded the way the parent has
# it, and returns the child's output and exit status. A child, because the
# failures these tests guard against end the process (#96): in the parent, a
# regression would stop the whole run instead of failing one test.
run_with_small_stack <- function(code, stack_kb = 1024L) {
  path <- system.file(package = "zusmt")
  load <- if (dir.exists(file.path(path, "Meta"))) {
    sprintf("library(zusmt, lib.loc = %s)", deparse(dirname(path)))
  } else {
    # A source tree under devtools: pkgload is there, and so is the build.
    sprintf("pkgload::load_all(%s, compile = FALSE, quiet = TRUE)", deparse(path))
  }
  script <- tempfile(fileext = ".R")
  on.exit(unlink(script), add = TRUE)
  writeLines(c(load, code), script)
  rscript <- file.path(R.home("bin"), "Rscript")
  command <- sprintf("ulimit -s %d && exec %s --vanilla %s 2>&1",
                     as.integer(stack_kb), shQuote(rscript), shQuote(script))
  output <- suppressWarnings(system2("sh", c("-c", shQuote(command)), stdout = TRUE))
  status <- attr(output, "status")
  list(output = output, status = if (is.null(status)) 0L else status)
}

# Skips where run_with_small_stack() cannot give a 1 MB stack that measures
# the solver.
skip_small_stack <- function() {
  skip_on_os("windows") # no ulimit
  # ASan builds R's own frames many times larger too, so a 1 MB child
  # measures R rather than the solver. The reason says "ASan", not the full
  # name: the sanitizers job fails on any log line naming AddressSanitizer,
  # and testthat prints skip reasons into the log it searches.
  skip_if(address_sanitized(), "1 MB is too small a stack under ASan")
}
