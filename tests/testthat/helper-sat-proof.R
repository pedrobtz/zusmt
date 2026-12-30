# Helpers for test-proof.R. Kept out of the test file so they exist whatever
# order shuffled tests run in.

drat_trim <- function() {
  found <- Sys.which("drat-trim")
  if (nzchar(found)) found else NULL
}

# Evaluates `expr` in a forked child and returns its value, or its error
# message. The child saves the value to a file and ends with SIGKILL instead
# of returning through mcexit(). Under valgrind, a child that exits runs
# glibc's cleanup, and that rewinds the R script the parent is still
# reading (pedrobtz/r-actions#189); a killed one does not. mcexit() ends in
# _exit(), so neither way flushes or closes anything in the child, and the
# tests see the same child either way. The valgrind job silences the
# children's own reports (native-checks.yml).
in_fork <- function(expr) {
  out <- tempfile(fileext = ".rds")
  on.exit(unlink(out))
  job <- parallel::mcparallel({
    value <- tryCatch(expr, error = function(e) conditionMessage(e))
    saveRDS(value, out)
    tools::pskill(Sys.getpid(), tools::SIGKILL)
  })
  # A killed child delivers nothing to mccollect(), which warns that it did
  # not; the value is in the file.
  suppressWarnings(parallel::mccollect(job))
  readRDS(out)
}
