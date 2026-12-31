# zusmt holds two solvers behind two kinds of external pointer: the SMT
# handle (smt_solver(), tagged in src/solver.cc) and the SAT handle
# (sat_solver(), tagged in src/zusat.c). Each half checks its own pointer's
# tag before dereferencing it, so a handle of one kind passed to the other
# half's functions is refused rather than read as the wrong struct.

test_that("an SMT handle is refused by the sat_* functions", {
  smt <- smt_solver("QF_LIA")
  expect_error(sat_n_vars(smt$ptr), "not a zusmt SAT solver handle")
  expect_error(sat_add(smt$ptr, list(c(1, 2))), "not a zusmt SAT solver handle")
  expect_error(
    sat_solve(structure(smt$ptr, class = "zusmt_sat_solver")),
    "not a zusmt SAT solver handle"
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

test_that("a SAT solver is not a zusmt_solver, and smt_* refuses it", {
  sat <- sat_solver(list(c(1, 2)))
  expect_s3_class(sat, "zusmt_sat_solver")
  # The SAT class shares the package prefix but not the SMT class: an
  # inherits() test for one must never accept the other.
  expect_false(inherits(sat, "zusmt_solver"))
  expect_false(inherits(smt_solver("QF_UF"), "zusmt_sat_solver"))
  expect_error(smt_check(sat), "must come from smt_solver")
  expect_error(smt_assert(sat, "(declare-const p Bool)"),
               "must come from smt_solver")
  expect_identical(sat_status(sat_solve(sat)), "sat")
})

test_that("a SAT solver restored by unserialize() or readRDS() is refused (#114)", {
  # Serialization keeps the class and drops the address, so a saved solver
  # comes back as a pointer to nothing: saveRDS(), save() and a restored
  # session all give one. Every call must refuse it, and print() must say so
  # in one piece rather than printing its header and then failing.
  live <- sat_solver(list(c(1, 2)))
  restored <- unserialize(serialize(live, NULL))
  path <- withr::local_tempfile(fileext = ".rds")
  saveRDS(live, path)
  reread <- readRDS(path)

  for (s in list(restored, reread)) {
    expect_s3_class(s, "zusmt_sat_solver")
    expect_error(sat_n_vars(s), "no longer valid")
    expect_error(sat_n_clauses(s), "no longer valid")
    expect_error(sat_add(s, c(1, 2)), "no longer valid")
    expect_error(sat_solve(s), "no longer valid")
    expect_error(sat_solutions(s), "no longer valid")
    expect_error(sat_limit(s, "conflicts", 1), "no longer valid")
    expect_error(sat_trace_proof(s, tempfile()), "no longer valid")
    expect_error(sat_reserve(s, 5), "no longer valid")

    shown <- capture.output(print(s))
    expect_length(shown, 1L)
    expect_match(shown, "^<zusmt_sat_solver>.*no longer valid")
  }

  # The original is untouched, and still prints its counts.
  expect_identical(sat_status(sat_solve(live)), "sat")
  shown <- capture.output(print(live))
  expect_match(shown[[2]], "variables: +2$")
  gc()
})
