# Run `code` under an elapsed time limit of `seconds`. R raises the limit's
# error at its next check, between evaluations or when CaDiCaL's terminator
# polls for an interrupt, so a sweep of limits lands one at each stage of a
# long call. Returns the error that stopped `code`, or NULL if none did.
#
# A limit reached while CaDiCaL polls has R print the error itself, before
# the package turns it into its own, so that output is captured.
catch_time_limit <- function(seconds, code) {
  result <- NULL
  utils::capture.output(
    result <- tryCatch(
      {
        setTimeLimit(elapsed = seconds, transient = TRUE)
        force(code)
        NULL
      },
      error = function(e) e,
      finally = setTimeLimit(elapsed = Inf)
    ),
    type = "message"
  )
  result
}

# TRUE if the limit stopped `code`.
with_time_limit <- function(seconds, code) {
  !is.null(catch_time_limit(seconds, code))
}

# A formula over 11 variables with a few hundred models, and the models by
# brute force, as enumerated_models() writes them.
interrupt_formula <- function() {
  with_test_seed(104, {
    lapply(1:10, function(i) sample(11L, 3L) * sample(c(-1L, 1L), 3L, TRUE))
  })
}

interrupt_formula_models <- function(formula) {
  brute_force_models(11L, function(m) {
    names(m) <- seq_along(m)
    satisfies_all(formula, m)
  })
}
