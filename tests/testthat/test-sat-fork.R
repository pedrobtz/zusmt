# A forked child collecting a solver that traces a proof (#98).
#
# Releasing a solver can write proof steps: ~Internal traces the deletion of
# garbage binary clauses it deferred, unless CaDiCaL's own File is already
# closed. In a child, the finalizer gives up its copy of the proof stream,
# and it used to fclose() the FILE before releasing the solver, so the
# release wrote to a stream already closed: EBADF on macOS, a use of freed
# memory on glibc, which ASan reports and which kills the child. Nothing R
# code can observe sees a write to a closed FILE, so the oracle here is that
# the child runs the finalizer to its end and the parent's proof is
# unchanged, and the ASan legs of native-checks.yml see the write itself.

test_that("a child collects a traced solver whose release writes, without harm (#98)", {
  skip_on_os("windows") # no fork()
  formula <- release_writing_formula()
  traced <- function(path) {
    s <- sat_solver()
    sat_trace_proof(s, path)
    sat_add(s, formula$clauses)
    expect_identical(sat_status(sat_solve(s)), formula$status)
    s
  }
  reference <- tempfile(fileext = ".drat")
  sat_close_proof(traced(reference))
  expected <- readBin(reference, "raw", file.size(reference))

  path <- tempfile(fileext = ".drat")
  s <- traced(path)
  # The child is not killed before the finalizer has run: in_fork() kills it
  # only after the value is saved.
  expect_identical(
    in_fork({
      rm(s)
      gc()
      "collected"
    }),
    "collected"
  )
  sat_close_proof(s)
  expect_identical(readBin(path, "raw", file.size(path) + 1L), expected)
})
