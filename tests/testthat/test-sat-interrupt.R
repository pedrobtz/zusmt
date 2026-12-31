# An interrupt, or a setTimeLimit() error, lands between two R-level
# evaluations. Before #103 a batch was an R loop of one .Call per clause, so
# one landing in that loop left part of the batch added and no auxiliary
# range recorded. These sweep a time limit across a large add, from before
# the encoding is built to after the last clause, and assert the solver
# holds all of the batch or none of it.

test_that("an interrupted cardinality constraint is added whole or not at all (#103)", {
  n <- 600L
  k <- 10L
  reference <- sat_solver()
  sat_reserve(reference, n)
  sat_at_most(reference, seq_len(n), k, "sequential")
  full <- sat_n_clauses(reference)
  top <- sat_n_vars(reference)
  expect_gt(top, n)

  elapsed <- fastest_elapsed(function() {
    s <- sat_solver()
    sat_reserve(s, n)
    sat_at_most(s, seq_len(n), k, "sequential")
  })
  limits <- seq(0.002, 2 * elapsed, length.out = 20)

  outcomes <- character()
  for (limit in limits) {
    s <- sat_solver()
    sat_reserve(s, n)
    stopped <- with_time_limit(
      limit,
      sat_at_most(s, seq_len(n), k, "sequential")
    )
    clauses <- sat_n_clauses(s)
    ranges <- aux_ranges(s)
    if (clauses == 0) {
      outcomes <- c(outcomes, "none")
      expect_equal(nrow(ranges), 0L)
      expect_equal(sat_n_vars(s), n)
      # nothing half-added constrains the retry
      sat_at_most(s, seq_len(n), k, "sequential")
      expect_equal(sat_n_clauses(s), full)
      expect_equal(sat_status(sat_solve(s, assumptions = seq_len(k))), "sat")
      expect_equal(
        sat_status(sat_solve(s, assumptions = seq_len(k + 1L))),
        "unsat"
      )
    } else {
      outcomes <- c(outcomes, "whole")
      expect_equal(clauses, full)
      expect_equal(ranges, matrix(c(n + 1L, top), ncol = 2L))
    }
    expect_true(stopped || clauses == full)
  }
  # the sweep reached both sides of the add, and an interrupt before it
  expect_true(all(c("none", "whole") %in% outcomes))
})

test_that("an interrupted sat_add() batch is added whole or not at all (#103)", {
  batch <- with_test_seed(103, {
    replicate(
      20000L,
      sample(400L, 3L) * sample(c(-1L, 1L), 3L, TRUE),
      simplify = FALSE
    )
  })
  reference <- sat_solver()
  sat_add(reference, batch)
  full <- sat_n_clauses(reference)

  elapsed <- fastest_elapsed(function() sat_add(sat_solver(), batch))
  limits <- seq(0.002, 2 * elapsed, length.out = 20)

  outcomes <- character()
  for (limit in limits) {
    s <- sat_solver()
    stopped <- with_time_limit(limit, sat_add(s, batch))
    clauses <- sat_n_clauses(s)
    expect_true(clauses %in% c(0, full))
    expect_true(stopped || clauses == full)
    outcomes <- c(outcomes, if (clauses == 0) "none" else "whole")
  }
  expect_true(all(c("none", "whole") %in% outcomes))
})
