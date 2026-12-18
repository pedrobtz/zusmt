unsat_solver <- function(...) {
  s <- smt_solver("QF_LIA", unsat_cores = TRUE, ...)
  smt_assert(s, "
    (declare-const x Int)
    (assert (! (> x 5) :named lower))
    (assert (! (< x 3) :named upper))
    (assert (! (= x 4) :named unrelated))
  ")
  expect_identical(smt_check(s), "unsat")
  s
}
