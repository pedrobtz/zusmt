# LRAT proofs checked against the CNF as write_dimacs() writes it (#97).
#
# The oracle is lrat_check() (helper-sat-lrat.R), which numbers the CNF's
# clauses 1..m and checks every step hint by hint, and lrat-check from the
# drat-trim repository as well when it is on the PATH.

test_that("the checker refuses CaDiCaL's own numbering and a corrupt hint", {
  # The proof the issue found for this CNF, numbered as CaDiCaL numbered it:
  # id 3 is a derived clause, so the CNF's clauses 3 to 5 became 4 to 6.
  cnf <- list(1, c(-1, 2, 3), c(-2, 3), c(2, -3), c(-2, -3))
  path <- tempfile(fileext = ".lrat")
  writeLines(
    c("3 2 3 0 1 2 0", "3 d 2 0", "7 -2 0 4 6 0", "8 3 0 7 3 0", "9 0 7 8 5 0"),
    path
  )
  expect_false(lrat_check(cnf, parse_text_lrat(path)))

  # The same proof renumbered 1, 2, 4, 5, 6 checks, and one antecedent
  # changed in it does not.
  writeLines(
    c(
      "6 2 3 0 1 2 0",
      "6 d 2 0",
      "10 -2 0 3 5 0",
      "11 3 0 10 6 0",
      "12 0 10 11 4 0"
    ),
    path
  )
  expect_true(lrat_check(cnf, parse_text_lrat(path)))
  writeLines(
    c(
      "6 2 3 0 1 2 0",
      "6 d 2 0",
      "10 -2 0 3 4 0",
      "11 3 0 10 6 0",
      "12 0 10 11 4 0"
    ),
    path
  )
  expect_false(lrat_check(cnf, parse_text_lrat(path)))
})

test_that("a unit and a clause it simplifies leave the numbering intact (#97)", {
  # Adding -1 2 3 after the unit 1 derives 2 3, which took the next id and
  # shifted every later clause by one.
  cnf <- list(1, c(-1, 2, 3), c(-2, 3), c(2, -3), c(-2, -3))
  for (binary in c(FALSE, TRUE)) {
    run <- trace_lrat(list(cnf), binary = binary)
    expect_identical(run$status, "unsat")
    expect_lrat_verified(run$cnf, run$path, binary = binary)
  }
})

test_that("clauses added after a solve keep their place in the CNF (#97)", {
  php <- pigeonhole_formula(5, 4)
  half <- length(php) %/% 2
  for (binary in c(FALSE, TRUE)) {
    run <- trace_lrat(
      list(php[seq_len(half)], php[-seq_len(half)]),
      binary = binary
    )
    expect_identical(run$status, "unsat")
    expect_lrat_verified(run$cnf, run$path, binary = binary)
  }
})

test_that("random formulas with a leading unit check, solved whole or in parts (#97)", {
  random_cnf <- function(n, m) {
    lapply(seq_len(m), function(i) sample(n, 3) * sample(c(-1, 1), 3, TRUE))
  }
  cases <- with_test_seed(46, {
    lapply(1:30, function(i) {
      f <- c(list(sample(c(-1, 1), 1) * sample(25, 1)), random_cnf(25, 150))
      list(f = f, cut = sort(sample(length(f), 2)))
    })
  })
  checked <- 0L
  for (case in cases) {
    f <- case$f
    cut <- case$cut
    run <- trace_lrat(list(
      f[seq_len(cut[1])],
      f[seq(cut[1] + 1L, cut[2])],
      f[-seq_len(cut[2])]
    ))
    if (identical(run$status, "unsat")) {
      expect_lrat_verified(run$cnf, run$path)
      checked <- checked + 1L
    }
  }
  # most of them are unsatisfiable at this ratio
  expect_gt(checked, 20L)
})

test_that("the blocking clauses of an enumeration are numbered as added (#97)", {
  f <- list(c(1, 2, 3), c(-1, -2), c(-2, -3))
  path <- tempfile(fileext = ".lrat")
  s <- sat_solver()
  sat_trace_proof(s, path, format = "lrat")
  sat_add(s, f)
  sols <- sat_solutions(s, limit = Inf)
  expect_true(sat_complete(sols))
  sat_close_proof(s)
  # each model is blocked by the clause that negates it, in the order found
  blocking <- lapply(split(sols, sols$solution), function(m) {
    ifelse(m$value, -m$variable, m$variable)
  })
  expect_lrat_verified(c(f, unname(blocking)), path)
})

test_that("VeriPB is refused rather than written without its header (#97)", {
  s <- sat_solver()
  sat_option(s, "veripb", 1)
  path <- tempfile(fileext = ".pbp")
  expect_error(
    sat_trace_proof(s, path),
    class = "zusmt_sat_unsupported_proof"
  )
  expect_false(sat_is_tracing(s))
})

test_that("an LRAT proof is renumbered when the solver is collected (#97)", {
  cnf <- list(1, c(-1, 2, 3), c(-2, 3), c(2, -3), c(-2, -3))
  path <- tempfile(fileext = ".lrat")
  local({
    s <- sat_solver()
    sat_trace_proof(s, path, format = "lrat")
    sat_add(s, cnf)
    sat_solve(s)
  })
  gc()
  expect_lrat_verified(cnf, path)
})
