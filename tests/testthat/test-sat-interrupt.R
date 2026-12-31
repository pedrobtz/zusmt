# An interrupt lands between two R-level evaluations, at the entry of a
# batch add or a solve, or at a poll of CaDiCaL's terminator. Before #103 a
# batch was an R loop of one .Call per clause, so one landing in that loop
# left part of the batch added and no auxiliary range recorded. These land
# an interrupt at every site an operation passes, through the test hook in
# src/zusat.c (#80; helper-sat-interrupt.R), and assert the terminal state at
# each.

test_that("an interrupted cardinality constraint is added whole or not at all (#103)", {
  n <- 600L
  k <- 10L
  reference <- sat_solver()
  sat_reserve(reference, n)
  sat_at_most(reference, seq_len(n), k, "sequential")
  full <- sat_n_clauses(reference)
  top <- sat_n_vars(reference)
  expect_gt(top, n)

  counted <- sat_solver()
  sat_reserve(counted, n)
  total <- count_sat_sites(sat_at_most(counted, seq_len(n), k, "sequential"))
  expect_gt(total, 0L)

  outcomes <- character()
  for (site in sweep_sites(total)) {
    s <- sat_solver()
    sat_reserve(s, n)
    stopped <- !is.null(catch_sat_interrupt(
      site,
      sat_at_most(s, seq_len(n), k, "sequential")
    ))
    expect_identical(stopped, site < total)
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
      2000L,
      sample(400L, 3L) * sample(c(-1L, 1L), 3L, TRUE),
      simplify = FALSE
    )
  })
  reference <- sat_solver()
  sat_add(reference, batch)
  full <- sat_n_clauses(reference)

  counted <- sat_solver()
  total <- count_sat_sites(sat_add(counted, batch))
  expect_gt(total, 0L)

  outcomes <- character()
  for (site in sweep_sites(total)) {
    s <- sat_solver()
    stopped <- !is.null(catch_sat_interrupt(site, sat_add(s, batch)))
    expect_identical(stopped, site < total)
    clauses <- sat_n_clauses(s)
    expect_true(clauses %in% c(0, full))
    expect_true(stopped || clauses == full)
    outcomes <- c(outcomes, if (clauses == 0) "none" else "whole")
    # the solver takes the batch afterwards either way
    if (clauses == 0) {
      sat_add(s, batch)
      expect_equal(sat_n_clauses(s), full)
    }
  }
  expect_true(all(c("none", "whole") %in% outcomes))
})

test_that("an interrupted sat_solutions() keeps every model it blocked (#104)", {
  formula <- interrupt_formula()
  expected <- interrupt_formula_models(formula)
  expect_gt(length(expected), 200L)
  vars <- seq_len(11L)

  # The solver is made outside the count, as in the sweep: making it from a
  # formula is a batch add, with a site of its own.
  counted <- sat_solver(formula)
  total <- count_sat_sites(sat_solutions(counted, limit = Inf, vars = vars))
  # a solve entry, a blocking add and at least one poll per model
  expect_gt(total, 2L * length(expected))

  # Each site costs two enumerations and their models as strings, so this
  # sweep takes fewer sites than the others.
  for (site in sweep_sites(total, most = 16L)) {
    s <- sat_solver(formula)
    cnd <- catch_sat_interrupt(
      site,
      sat_solutions(s, limit = Inf, vars = vars)
    )
    if (site == total) {
      expect_null(cnd)
      next
    }
    expect_s3_class(cnd, "zusmt_sat_interrupted")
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
  }
})

test_that("an interrupt inside CaDiCaL's solve has class zusmt_sat_interrupted (#104, #80)", {
  # Site 0 is the solve's entry, so site 1 is the terminator's first poll.
  s <- sat_solver(pigeonhole(6, 5))
  counted <- sat_solver(pigeonhole(6, 5))
  expect_gt(count_sat_sites(sat_solve(counted)), 1L)
  cnd <- catch_sat_interrupt(1L, sat_solve(s))
  expect_s3_class(cnd, "zusmt_sat_interrupted")
  expect_s3_class(cnd, "zusmt_error")
  expect_match(conditionMessage(cnd), "solve interrupted")
  expect_true(.Call(zusat_usable, s))
  # the solver stopped cleanly, and a later solve decides (#80)
  expect_identical(sat_status(sat_solve(s)), "unsat")

  # inside an enumeration, the same class, carrying no models
  s <- sat_solver(pigeonhole(6, 5))
  cnd <- catch_sat_interrupt(1L, sat_solutions(s))
  expect_s3_class(cnd, "zusmt_sat_interrupted")
  expect_equal(sat_n_solutions(cnd$solutions), 0L)
  expect_false(sat_complete(cnd$solutions))
  expect_identical(sat_status(sat_solve(s)), "unsat")
})

test_that("an interrupt inside CaDiCaL's simplify leaves a solver that decides (#80)", {
  # Inprocessing polls the terminator; simplify has no entry site.
  counted <- sat_solver(pigeonhole(6, 5))
  polls <- count_sat_sites(sat_simplify(counted))
  expect_gt(polls, 0L)
  for (site in sweep_sites(polls, most = 5L)) {
    s <- sat_solver(pigeonhole(6, 5))
    cnd <- catch_sat_interrupt(site, sat_simplify(s))
    if (site == polls) {
      expect_null(cnd)
    } else {
      expect_s3_class(cnd, "zusmt_sat_interrupted")
      expect_match(conditionMessage(cnd), "simplify interrupted")
    }
    expect_true(.Call(zusat_usable, s))
    expect_identical(sat_status(sat_solve(s)), "unsat")
  }
})

test_that("an interrupted enumeration leaves no constraint pending (#104)", {
  formula <- interrupt_formula()
  vars <- seq_len(11L)
  counted <- sat_solver(formula)
  total <- count_sat_sites(
    sat_solutions(counted, limit = Inf, vars = vars, constraint = 1)
  )
  sites <- sweep_sites(total)
  pending <- logical()
  for (site in sites[sites < total]) {
    s <- sat_solver(formula)
    cnd <- catch_sat_interrupt(
      site,
      sat_solutions(s, limit = Inf, vars = vars, constraint = 1)
    )
    expect_s3_class(cnd, "zusmt_sat_interrupted")
    pending <- c(pending, .Call(zusat_constraint_pending, s))
  }
  expect_gt(length(pending), 0L)
  expect_false(any(pending))
})
