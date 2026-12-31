# Run `code` under an elapsed time limit of `seconds`. R raises the limit's
# error at its next check between evaluations, the same points an interrupt
# reaches, so a sweep of limits lands one at each stage of a long call.
# Returns TRUE if the limit stopped `code`.
with_time_limit <- function(seconds, code) {
  setTimeLimit(elapsed = seconds, transient = TRUE)
  on.exit(setTimeLimit(elapsed = Inf), add = TRUE)
  tryCatch(
    {
      force(code)
      FALSE
    },
    error = function(e) TRUE
  )
}
