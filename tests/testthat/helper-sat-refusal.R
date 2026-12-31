# Helpers for test-sat-refusal.R, here so that they exist whatever order
# shuffled tests run in.

# Sets a CaDiCaL option through the C entry point, as any route into the
# package other than sat_option() would.
set_option_unchecked <- function(s, name, value) {
  .Call(zusat_set_option, s, name, as.integer(value))
}

# CaDiCaL prints its refusal before raising it; this keeps that out of the
# test log. The error is CaDiCaL's own and has no class, so the tests assert
# the state it leaves (zusmt_sat_unusable on the next call) instead.
expect_cadical_refusal <- function(expr, info = NULL) {
  utils::capture.output(
    expect_error(expr, info = info),
    type = "message"
  )
  invisible()
}
