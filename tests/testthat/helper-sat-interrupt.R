# Run `code` under an elapsed time limit of `seconds`. R raises the limit's
# error at its next check, between evaluations or when CaDiCaL's terminator
# polls for an interrupt, so a sweep of limits lands one at each stage of a
# long call. Returns the error that stopped `code`, or NULL if none did.
#
# A limit reached while CaDiCaL polls has R print the error itself, before
# the package turns it into its own, so that output is captured.
#
# A limit can also expire inside a long .Call, which has no check, and then
# land at the first check after `code` has returned: in the `finally` that
# lifts the limit, or in capture.output() unwinding. That error is outside
# the inner handler, and it escaped the test on the ASan and UBSan legs. The
# outer tryCatch() takes it, and the result stays NULL, since `code` ran to
# the end. R lifts a limit when it raises it, so it cannot land twice.
catch_time_limit <- function(seconds, code) {
  result <- NULL
  tryCatch(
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
    ),
    error = function(e) NULL
  )
  setTimeLimit(elapsed = Inf)
  result
}

# TRUE if the limit stopped `code`.
with_time_limit <- function(seconds, code) {
  !is.null(catch_time_limit(seconds, code))
}

# The outcomes of a sweep of time limits across an add, from before it
# starts to after it ends: `run(limit)` returns "none" or "whole", and the
# caller asserts it saw both. Where a limit lands depends on how often the
# build reaches an interrupt check, and the nold leg once saw only one side
# of the add in 20 limits. So a round that misses one side is repeated with
# the limits moved towards it, halved for "none" and doubled for "whole", up
# to `rounds` rounds. The assertions in `run` hold for every limit swept.
sweep_add <- function(limits, run, rounds = 6L) {
  outcomes <- character()
  for (round in seq_len(rounds)) {
    for (limit in limits) {
      outcomes <- c(outcomes, run(limit))
    }
    if (!"none" %in% outcomes) {
      limits <- limits / 2
    } else if (!"whole" %in% outcomes) {
      limits <- limits * 2
    } else {
      break
    }
  }
  outcomes
}

# The results of a sweep of time limits across an enumeration: `run(limit)`
# returns NULL when its limit did not land, and anything else when it did.
# A time limit is checked only where R checks for an interrupt, and the
# byte-compiled loop of an installed package reaches such points far less
# often than load_all()'s interpreted one: across a 9 ms enumeration, one
# limit in eight landed, and on Windows none in 80. So the enumeration is
# long (interrupt_formula()), and the sweep repeats at shifted limits until
# `want` have landed or `rounds` sweeps have run; the caller asserts on how
# many did.
sweep_time_limits <- function(elapsed, run, want = 3L, rounds = 10L) {
  landed <- list()
  for (round in seq_len(rounds)) {
    shift <- (round - 1) / rounds * 0.1
    for (limit in (seq(0.1, 0.9, length.out = 8) + shift) * elapsed) {
      result <- run(limit)
      if (!is.null(result)) {
        landed[[length(landed) + 1L]] <- result
      }
      if (length(landed) >= want) {
        return(landed)
      }
    }
  }
  landed
}

# A formula over 14 variables with about 9,000 models, and the models by
# brute force, as enumerated_models() writes them. An enumeration of it
# takes about 0.2 s, long enough for a time limit to land on every builder;
# one over 11 variables with 748 models landed none on Windows. The brute
# force evaluates each clause over the whole truth table at once, so 16,384
# assignments cost milliseconds rather than a second of satisfies_all().
interrupt_formula <- function() {
  with_test_seed(104, {
    lapply(1:6, function(i) sample(14L, 3L) * sample(c(-1L, 1L), 3L, TRUE))
  })
}

interrupt_formula_models <- function(formula, n_vars = 14L) {
  grid <- as.matrix(expand.grid(rep(list(c(FALSE, TRUE)), n_vars)))
  keep <- rep(TRUE, nrow(grid))
  for (clause in formula) {
    satisfied <- rep(FALSE, nrow(grid))
    for (lit in clause) {
      satisfied <- satisfied | if (lit > 0) grid[, lit] else !grid[, -lit]
    }
    keep <- keep & satisfied
  }
  kept <- grid[keep, , drop = FALSE]
  sort(do.call(paste0, lapply(seq_len(n_vars), function(j) {
    as.integer(kept[, j])
  })))
}
