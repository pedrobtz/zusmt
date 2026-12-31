# The SAT interrupt hook (#80). Every interrupt site in src/zusat.c -- the
# entry of each batch add and each solve, and each poll of CaDiCaL's
# terminator -- counts down a countdown, and the site where it reaches zero
# behaves as a user interrupt there would: an entry signals R's interrupt
# condition before the call changes anything, and a poll makes the
# terminator report an interrupt, so CaDiCaL stops and the solve raises
# zusmt_sat_interrupted. arm_sat_interrupt(n) arms it to fire at the n-th
# site from now, counted from 0, and n < 0 disarms it; each call returns the
# number of sites passed since the one before. Sweeping n over every site an
# operation has lands an interrupt at each in turn, the same on every
# builder, where a sweep of setTimeLimit() values landed only where a build
# happened to check for one.
arm_sat_interrupt <- function(n) {
  .Call(zusat_arm_test_interrupt, as.integer(n))
}

# The number of interrupt sites `code` passes with nothing firing.
count_sat_sites <- function(code) {
  arm_sat_interrupt(-1L)
  force(code)
  arm_sat_interrupt(-1L)
}

# Run `code` with the hook firing at site `n`. Returns the condition that
# stopped it, or NULL if `code` ran to the end.
catch_sat_interrupt <- function(n, code) {
  arm_sat_interrupt(n)
  on.exit(arm_sat_interrupt(-1L))
  tryCatch(
    {
      force(code)
      NULL
    },
    interrupt = function(cnd) cnd,
    error = function(cnd) cnd
  )
}

# The sites to sweep for an operation with `total` of them: every one, or
# `most` spread from the first to the last, and then `total` itself, where
# nothing fires.
sweep_sites <- function(total, most = 40L) {
  sites <- if (total <= most) {
    seq_len(total) - 1L
  } else {
    unique(as.integer(round(seq(0, total - 1, length.out = most))))
  }
  c(sites, total)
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
