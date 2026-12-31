test_that("all models of a small formula are found", {
  # (x1 OR x2) has exactly three models over {x1, x2}
  sols <- sat_solutions(list(c(1, 2)))

  expect_equal(sat_status(sols), "sat")
  expect_equal(sat_n_solutions(sols), 3L)
  expect_true(sat_complete(sols))
})

test_that("every enumerated model satisfies the formula, and none repeats", {
  formula <- list(c(1, 2, -3), c(-1, 3), c(-2, 3))
  sols <- sat_solutions(formula)

  expect_true(sat_complete(sols))
  expect_gt(sat_n_solutions(sols), 0L)

  by_solution <- split(sols, sols$solution)
  assignments <- character()

  for (one in by_solution) {
    m <- stats::setNames(one$value, one$variable)
    expect_true(satisfies_all(formula, m))
    assignments <- c(assignments, paste(one$value, collapse = ""))
  }

  # distinctness is the whole point of blocking clauses
  expect_equal(anyDuplicated(assignments), 0L)
})

test_that("projection collapses models that differ only outside vars", {
  # x3 is unconstrained, so over {x1,x2,x3} each model of (x1 OR x2)
  # appears twice -- once per polarity of x3
  formula <- list(c(1, 2))

  all_vars <- sat_solutions(formula, vars = 1:3)
  projected <- sat_solutions(formula, vars = 1:2)

  expect_equal(sat_n_solutions(all_vars), 6L)
  expect_equal(sat_n_solutions(projected), 3L)
})

test_that("projection reports only the requested variables", {
  sols <- sat_solutions(list(c(1, 2), c(3, 4)), vars = c(1, 2))
  expect_setequal(unique(sols$variable), c(1L, 2L))
})

test_that("limit truncates and says so", {
  sols <- sat_solutions(list(c(1, 2)), limit = 2)

  expect_equal(sat_n_solutions(sols), 2L)
  expect_false(sat_complete(sols))
})

test_that("an exhausted enumeration is marked complete", {
  sols <- sat_solutions(list(c(1, 2)), limit = 100)

  expect_equal(sat_n_solutions(sols), 3L)
  expect_true(sat_complete(sols))
})

test_that("an unsatisfiable formula enumerates to nothing", {
  sols <- sat_solutions(list(1, -1))

  expect_equal(sat_status(sols), "unsat")
  expect_equal(sat_n_solutions(sols), 0L)
  expect_equal(nrow(sols), 0L)
  expect_true(sat_complete(sols))
})

test_that("assumptions constrain every solve in the enumeration", {
  sols <- sat_solutions(list(c(1, 2)), assumptions = -1)

  # with x1 false, x2 must be true: exactly one model
  expect_equal(sat_n_solutions(sols), 1L)
  expect_true(sat_complete(sols))
  expect_true(sols$value[sols$variable == 2L])
})

test_that("limit of zero returns nothing without solving", {
  sols <- sat_solutions(list(c(1, 2)), limit = 0)
  expect_equal(sat_n_solutions(sols), 0L)
})

test_that("enumerating from a solver consumes it", {
  # documented behaviour: blocking clauses are permanent
  s <- sat_solver(list(c(1, 2)))
  sols <- sat_solutions(s)

  expect_equal(sat_n_solutions(sols), 3L)
  # every model has been blocked, so the solver is now unsatisfiable
  expect_equal(sat_status(sat_solve(s)), "unsat")
})

test_that("negative literals are rejected as vars", {
  expect_error(sat_solutions(list(c(1, 2)), vars = -1), "not negative literals")
})

test_that("limit must be a single non-negative number", {
  expect_error(sat_solutions(list(c(1, 2)), limit = -1), "non-negative")
  expect_error(sat_solutions(list(c(1, 2)), limit = c(1, 2)), "single")
})

test_that("solutions print with a status line", {
  sols <- sat_solutions(list(c(1, 2)))
  expect_output(print(sols), "zusmt_sat_solutions")
  expect_output(print(sols), "3 solutions")
})

test_that("a truncated enumeration says so when printed", {
  sols <- sat_solutions(list(c(1, 2)), limit = 1)
  expect_output(print(sols), "stopped at limit")
})

test_that("sat_limit() bounds every solve of sat_solutions(), not only the first (#63)", {
  # Variable 1 is in every clause of a 7-into-6 pigeonhole over variables
  # 2 to 43, so the first model (1 true) costs no conflicts; blocking it
  # leaves the pigeonhole, which needs many. CaDiCaL resets limits after
  # each solve, and only the first solve was bounded.
  shifted <- lapply(pigeonhole(7, 6), function(clause) {
    c(1, clause + sign(clause))
  })

  s <- sat_solver(shifted)
  sat_limit(s, "conflicts", 0)
  sols <- sat_solutions(s, vars = 1)
  expect_identical(sat_n_solutions(sols), 1L)
  expect_identical(attr(sols, "stopped"), "unknown")
  expect_false(sat_complete(sols))
  # The limits went with the enumeration, as they go with one solve: the
  # next solve is unbounded and decides the pigeonhole.
  expect_identical(sat_status(sat_solve(s)), "unsat")

  # The other side: unbounded, or with a budget each solve can meet, the same
  # enumeration is exhausted after its one model.
  unbounded <- sat_solutions(sat_solver(shifted), vars = 1)
  expect_identical(sat_n_solutions(unbounded), 1L)
  expect_true(sat_complete(unbounded))
  generous <- sat_solver(shifted)
  sat_limit(generous, "conflicts", 1e6)
  expect_true(sat_complete(sat_solutions(generous, vars = 1)))
})

test_that("sat_solutions(limit = 0) consumes pending limits too (#105)", {
  for (name in c("conflicts", "decisions")) {
    # the control: the limit, left pending, stops the next solve
    held <- sat_solver(pigeonhole(8, 7))
    sat_limit(held, name, 0)
    expect_equal(sat_status(sat_solve(held)), "unknown")

    s <- sat_solver(pigeonhole(8, 7))
    sat_limit(s, name, 0)
    sols <- sat_solutions(s, limit = 0)
    expect_equal(sat_n_solutions(sols), 0L)
    expect_false(sat_complete(sols))
    expect_length(.Call(zusat_limits_pending, s), 0L)
    expect_equal(sat_status(sat_solve(s)), "unsat")
  }
})

test_that("an enumeration leaves no limit pending, whatever its limit (#105)", {
  for (limit in c(0, 1, Inf)) {
    s <- sat_solver(list(c(1, 2)))
    sat_limit(s, "conflicts", 5)
    sat_limit(s, "decisions", 7)
    sat_solutions(s, limit = limit)
    expect_length(.Call(zusat_limits_pending, s), 0L)
  }
})

test_that("a limit consumed by sat_solve() or sat_simplify() does not bound sat_solutions() (#116)", {
  # A limit lasts one solve. One spent by an earlier sat_solve() or
  # sat_simplify() must not be applied again to the enumeration after it,
  # or the pigeonhole below stops as unknown on its first conflict.
  shifted <- lapply(pigeonhole(7, 6), function(clause) c(1, clause + sign(clause)))

  solved <- sat_solver(shifted)
  sat_limit(solved, "conflicts", 0)
  sat_solve(solved)
  sols <- sat_solutions(solved, vars = 1)
  expect_identical(sat_n_solutions(sols), 1L)
  expect_true(sat_complete(sols))

  # For sat_simplify(), variable 1 must not be pure: in `shifted` it is, so
  # inprocessing eliminates it with every clause it is in, and the
  # enumeration then needs no conflicts with or without a limit. The extra
  # clause keeps it, and the first model (1 and 44 true) still costs none.
  kept <- c(shifted, list(c(-1, 44)))
  simplified <- sat_solver(kept)
  sat_limit(simplified, "conflicts", 0)
  expect_identical(sat_simplify(simplified), "unknown")
  sols <- sat_solutions(simplified, vars = 1)
  expect_identical(sat_n_solutions(sols), 1L)
  expect_true(sat_complete(sols))
})
