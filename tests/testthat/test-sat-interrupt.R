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

  outcomes <- sweep_add(limits, function(limit) {
    s <- sat_solver()
    sat_reserve(s, n)
    stopped <- with_time_limit(
      limit,
      sat_at_most(s, seq_len(n), k, "sequential")
    )
    clauses <- sat_n_clauses(s)
    ranges <- aux_ranges(s)
    if (clauses == 0) {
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
      expect_equal(clauses, full)
      expect_equal(ranges, matrix(c(n + 1L, top), ncol = 2L))
    }
    expect_true(stopped || clauses == full)
    if (clauses == 0) "none" else "whole"
  })
  # the sweep reached both sides of the add, and an interrupt before it
  expect_true(
    all(c("none", "whole") %in% outcomes),
    info = paste(names(table(outcomes)), table(outcomes), collapse = ", ")
  )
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

  outcomes <- sweep_add(limits, function(limit) {
    s <- sat_solver()
    stopped <- with_time_limit(limit, sat_add(s, batch))
    clauses <- sat_n_clauses(s)
    expect_true(clauses %in% c(0, full))
    expect_true(stopped || clauses == full)
    if (clauses == 0) "none" else "whole"
  })
  expect_true(
    all(c("none", "whole") %in% outcomes),
    info = paste(names(table(outcomes)), table(outcomes), collapse = ", ")
  )
})

test_that("an interrupted sat_solutions() keeps every model it blocked (#104)", {
  formula <- interrupt_formula()
  expected <- interrupt_formula_models(formula)
  expect_gt(length(expected), 200L)
  vars <- seq_len(11L)

  elapsed <- fastest_elapsed(function() {
    sat_solutions(sat_solver(formula), limit = Inf, vars = vars)
  })
  landed <- sweep_time_limits(elapsed, function(limit) {
    s <- sat_solver(formula)
    cnd <- catch_time_limit(
      limit,
      sat_solutions(s, limit = Inf, vars = vars)
    )
    if (is.null(cnd)) {
      return(NULL)
    }
    partial <- cnd$solutions
    expect_s3_class(partial, "zusmt_sat_solutions")
    expect_false(sat_complete(partial))
    expect_identical(attr(partial, "stopped"), "interrupted")
    found <- enumerated_models(partial)
    expect_true(all(found %in% expected))
    expect_false(anyDuplicated(found) > 0L)

    # the solver blocked exactly those models, the last perhaps not yet
    rest <- sat_solutions(s, limit = Inf, vars = vars)
    expect_true(sat_complete(rest))
    again <- enumerated_models(rest)
    expect_lte(length(intersect(found, again)), 1L)
    expect_identical(sort(union(found, again)), expected)
    TRUE
  })
  expect_gt(length(landed), 0L)
})

test_that("an interrupt inside CaDiCaL's solve has class zusmt_sat_interrupted (#104)", {
  # 10 into 9 takes several seconds, so the limit lands inside the solve
  s <- sat_solver(pigeonhole(10, 9))
  cnd <- catch_time_limit(0.3, sat_solve(s))
  expect_s3_class(cnd, "zusmt_sat_interrupted")
  expect_s3_class(cnd, "zusmt_error")
  expect_true(.Call(zusat_usable, s))

  # inside an enumeration, the same class, carrying no models
  cnd <- catch_time_limit(0.3, sat_solutions(s))
  expect_s3_class(cnd, "zusmt_sat_interrupted")
  expect_equal(sat_n_solutions(cnd$solutions), 0L)
  expect_false(sat_complete(cnd$solutions))
})

test_that("an interrupted enumeration leaves no constraint pending (#104)", {
  # Longer than interrupt_formula(): about 4,700 models under the
  # constraint, 0.1 s on a fast machine. Over that formula's 374 models,
  # 9 ms, Windows landed none of 80 limits, since a limit lands only where R
  # checks for an interrupt. Nothing here needs the models by brute force.
  formula <- with_test_seed(104, {
    lapply(1:6, function(i) sample(14L, 3L) * sample(c(-1L, 1L), 3L, TRUE))
  })
  vars <- seq_len(14L)
  elapsed <- fastest_elapsed(function() {
    sat_solutions(sat_solver(formula), limit = Inf, vars = vars, constraint = 1)
  })
  pending <- unlist(sweep_time_limits(elapsed, function(limit) {
    s <- sat_solver(formula)
    cnd <- catch_time_limit(
      limit,
      sat_solutions(s, limit = Inf, vars = vars, constraint = 1)
    )
    if (is.null(cnd)) NULL else .Call(zusat_constraint_pending, s)
  }))
  expect_gt(length(pending), 0L)
  expect_false(any(pending))
})
