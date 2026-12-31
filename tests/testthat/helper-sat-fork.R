# Helpers for test-sat-fork.R, here so that they exist whatever order
# shuffled tests run in.

# Few solves leave a garbage binary clause for the release to trace. This one
# does: a build counting CaDiCaL's deferred deletions saw one at its release,
# and on macOS a stdio interposer saw the child write to the closed FILE
# before the fix and not after.
release_writing_formula <- function() {
  clauses <- with_test_seed(14, {
    lapply(1:640, function(i) sample(150, 3) * sample(c(-1, 1), 3, TRUE))
  })
  list(clauses = clauses, status = "unsat")
}
