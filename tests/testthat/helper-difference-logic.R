expect_unsupported <- function(solver, text) {
  expect_error(smt_assert(solver, text), class = "zusmt_unsupported_input")
}
