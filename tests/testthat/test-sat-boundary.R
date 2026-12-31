# The C side of the SAT half, called directly. The R layer validates every
# argument before its .Call, so the checks in src/zusat.c behind it are
# reached by no other test, and deleting one survived the suite (#115). They
# are the last line of defence for anything that reaches C another way, and
# the variable ceiling among them is what stands between a stray literal and
# the OOM killer. test-boundary.R does the same for the SMT half.
#
# The entry points take what the R layer passes: a batch of clauses with an
# optional auxiliary range (#103), and a solve with an optional constraint and
# limits for that solve alone (#104). These two wrap the common case.
add_clause_c <- function(s, lits) .Call(zusat_add_clauses, s, list(lits), NULL)
solve_c <- function(s, assumptions) .Call(zusat_solve, s, assumptions, NULL, NULL)

test_that("every literal entry point refuses NA, 0 and one past the ceiling", {
  max <- .Call(zusat_max_var_get)
  s <- sat_solver(list(c(1L, 2L)))
  expect_identical(solve_c(s, integer()), "sat")

  entries <- list(
    add_clauses = function(lits) add_clause_c(s, lits),
    add_clauses_later = function(lits) {
      .Call(zusat_add_clauses, s, list(1L, lits), NULL)
    },
    solve = function(lits) solve_c(s, lits),
    solve_constraint = function(lits) .Call(zusat_solve, s, integer(), lits, NULL),
    constrain = function(lits) .Call(zusat_constrain, s, lits),
    fixed = function(lits) .Call(zusat_fixed, s, lits)
  )
  for (name in names(entries)) {
    call <- entries[[name]]
    expect_error(call(c(1L, NA)), "must not be NA", info = name)
    expect_error(call(c(1L, 0L)), "0 is not a valid literal", info = name)
    expect_error(call(c(1L, max + 1L)), "exceeds the maximum", info = name)
    expect_error(call(c(1L, -(max + 1L))), "exceeds the maximum", info = name)
  }
})

test_that("the result entry points check their literals too", {
  max <- .Call(zusat_max_var_get)
  sat <- sat_solver(list(c(1L, 2L)))
  expect_identical(solve_c(sat, integer()), "sat")
  expect_error(.Call(zusat_value, sat, c(1L, NA)), "must not be NA")
  expect_error(.Call(zusat_value, sat, 0L), "0 is not a valid literal")
  expect_error(.Call(zusat_value, sat, max + 1L), "exceeds the maximum")

  unsat <- sat_solver(list(1L))
  expect_identical(solve_c(unsat, -1L), "unsat")
  expect_error(.Call(zusat_failed, unsat, NA_integer_), "must not be NA")
  expect_error(.Call(zusat_failed, unsat, -(max + 1L)), "exceeds the maximum")
})

test_that("the ceiling itself and its negation are accepted in C", {
  # The other side of the straddle: the check is `>`, not `>=`.
  max <- .Call(zusat_max_var_get)
  s <- sat_solver()
  expect_null(add_clause_c(s, c(max, -(max - 1L))))
  expect_identical(.Call(zusat_n_vars, s), max)
})

test_that("each entry point refuses an argument of the wrong type", {
  s <- sat_solver()
  expect_error(add_clause_c(s, c(1, 2)), "integer vector")
  expect_error(.Call(zusat_add_clauses, s, c(1L, 2L), NULL), "must be a list")
  expect_error(
    .Call(zusat_add_clauses, s, list(1L), c(1, 2)),
    "auxiliary ranges must be an integer matrix"
  )
  expect_error(solve_c(s, 1), "integer vector")
  expect_error(.Call(zusat_solve, s, integer(), 1, NULL), "integer vector")
  expect_error(
    .Call(zusat_solve, s, integer(), NULL, 1),
    "named integer vector"
  )
  expect_error(
    .Call(zusat_solve, s, integer(), NULL, c(no_such_limit = 1L)),
    "named integer vector"
  )
  expect_error(
    .Call(zusat_solve, s, integer(), NULL, c(conflicts = NA_integer_)),
    "named integer vector"
  )
  expect_error(.Call(zusat_constrain, s, 1), "integer vector")
  expect_error(.Call(zusat_fixed, s, 1), "integer vector")
  expect_error(.Call(zusat_value, s, 1), "integer vector")
  expect_error(.Call(zusat_failed, s, 1), "integer vector")
  scratch <- tempfile(fileext = ".raw")
  expect_error(.Call(zusat_trace_proof, s, 1L, scratch), "single string")
  expect_error(.Call(zusat_trace_proof, s, c("a", "b"), scratch), "single string")
  expect_error(
    .Call(zusat_trace_proof, s, tempfile(), NULL),
    "scratch path must be a single string"
  )
  expect_error(.Call(zusat_reserve, s, 1), "single integer")
  expect_error(.Call(zusat_reserve, s, NA_integer_), "single integer")
  expect_error(.Call(zusat_reserve, s, 1:2), "single integer")
  # Not a handle at all.
  expect_error(.Call(zusat_n_vars, list()), "invalid solver handle")
})

test_that("options and limits are checked in C", {
  s <- sat_solver()
  expect_error(.Call(zusat_get_option, s, 1L), "single string")
  expect_error(.Call(zusat_get_option, s, NA_character_), "single string")
  expect_error(.Call(zusat_get_option, s, "no_such_option"), "unknown option")
  expect_error(.Call(zusat_set_option, s, "no_such_option", 1L), "unknown option")
  expect_error(.Call(zusat_set_option, s, "seed", 1), "single integer")
  expect_error(.Call(zusat_set_option, s, "seed", NA_integer_), "single integer")
  expect_error(.Call(zusat_set_option, s, "seed", 1:2), "single integer")

  expect_error(.Call(zusat_limit, s, 1L, 1L), "single string")
  expect_error(.Call(zusat_limit, s, c("conflicts", "decisions"), 1L),
               "single string")
  expect_error(.Call(zusat_limit, s, "conflicts", 1), "single integer")
  expect_error(.Call(zusat_limit, s, "conflicts", NA_integer_), "single integer")
  # Nothing was recorded by the refused calls.
  expect_length(.Call(zusat_limits_pending, s), 0L)
})

test_that("an option with a finite range is refused one past each end", {
  s <- sat_solver()
  bounds <- .Call(zusat_option_bounds, "arenatype")
  expect_length(bounds, 2L)
  expect_error(
    .Call(zusat_set_option, s, "arenatype", bounds[[2]] + 1L),
    "must be between"
  )
  expect_error(
    .Call(zusat_set_option, s, "arenatype", bounds[[1]] - 1L),
    "must be between"
  )
  expect_identical(.Call(zusat_set_option, s, "arenatype", bounds[[2]]), bounds[[2]])
})

test_that("reserve is bounded in C at 0 and at the ceiling", {
  max <- .Call(zusat_max_var_get)
  s <- sat_solver()
  expect_error(.Call(zusat_reserve, s, -1L), "between 0 and")
  expect_error(.Call(zusat_reserve, s, max + 1L), "between 0 and")
  expect_identical(.Call(zusat_reserve, s, 0L), 0L)
  expect_identical(.Call(zusat_reserve, s, 5L), 5L)
})

test_that("C refuses a proof started after the solver left configuring", {
  added <- sat_solver()
  add_clause_c(added, c(1L, 2L))
  expect_error(
    .Call(zusat_trace_proof, added, tempfile(fileext = ".drat"), tempfile()),
    "start tracing before adding clauses"
  )
  solved <- sat_solver()
  solve_c(solved, integer())
  expect_error(
    .Call(zusat_trace_proof, solved, tempfile(fileext = ".drat"), tempfile()),
    "start tracing before adding clauses"
  )

  # The other side: a fresh solver starts one, and a second is refused.
  fresh <- sat_solver()
  path <- tempfile(fileext = ".drat")
  expect_null(.Call(zusat_trace_proof, fresh, path, tempfile()))
  expect_error(.Call(zusat_trace_proof, fresh, path, tempfile()), "already tracing")
  .Call(zusat_close_proof, fresh)
  expect_error(.Call(zusat_close_proof, fresh), "not tracing")
})

test_that("C refuses results and conclusions with no solve behind them", {
  s <- sat_solver(list(c(1L, 2L)))
  expect_error(.Call(zusat_value, s, 1L), "no model available")
  expect_error(.Call(zusat_failed, s, 1L), "no failed assumptions")
  expect_error(.Call(zusat_constraint_failed, s), "returned \"unsat\"")
  expect_error(.Call(zusat_conclude, s), "no solve to conclude")
  expect_identical(solve_c(s, integer()), "sat")
  # A sat answer is not an unsat one.
  expect_error(.Call(zusat_failed, s, 1L), "no failed assumptions")
  expect_error(.Call(zusat_constraint_failed, s), "returned \"unsat\"")
})
