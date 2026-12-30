# zusmt holds two solvers behind two kinds of external pointer: the SMT
# handle (smt_solver(), tagged in src/solver.cc) and the SAT handle
# (sat_solver(), tagged in src/zusat.c). Each half checks its own pointer's
# tag before dereferencing it, so a handle of one kind passed to the other
# half's functions is refused rather than read as the wrong struct.

test_that("an SMT handle is refused by the sat_* functions", {
  smt <- smt_solver("QF_LIA")
  expect_error(sat_n_vars(smt$ptr), "not a zusat solver handle")
  expect_error(sat_add(smt$ptr, list(c(1, 2))), "not a zusat solver handle")
  expect_error(
    sat_solve(structure(smt$ptr, class = "zusat_solver")),
    "not a zusat solver handle"
  )
  # The SMT solver is untouched and still usable.
  smt_assert(smt, "(declare-const x Int) (assert (> x 3))")
  expect_identical(smt_check(smt), "sat")
})

test_that("a SAT handle is refused by the smt_* functions", {
  sat <- sat_solver(list(c(1, 2)))
  disguised <- structure(list(ptr = sat, logic = "QF_UF"),
                         class = "zusmt_solver")
  expect_error(smt_check(disguised), "not a zusmt solver handle")
  expect_error(smt_assert(disguised, "(declare-const p Bool)"),
               "not a zusmt solver handle")
  expect_error(smt_release(disguised), "not a zusmt solver handle")
  # The SAT solver is untouched and still usable.
  expect_identical(sat_status(sat_solve(sat)), "sat")
})
