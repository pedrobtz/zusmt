# A and B conflict only through y: A forces y >= 6, B forces y < 3. x belongs
# to A alone and z to B alone, so a correct interpolant can mention only y.
DECLS <- "(declare-const x Int) (declare-const y Int) (declare-const z Int)"
A_BODY <- "(and (> x 5) (= y x))"
B_BODY <- "(and (< z 3) (= z y))"

conflicting <- function() {
  s <- smt_solver("QF_LIA", interpolants = TRUE)
  smt_assert(s, sprintf("%s (assert (! %s :named A)) (assert (! %s :named B))",
                        DECLS, A_BODY, B_BODY))
  expect_identical(smt_check(s), "unsat")
  s
}

# Ask the solver whether a formula holds, rather than inspecting text.
unsat_with <- function(...) {
  v <- smt_solver("QF_LIA")
  smt_assert(v, paste(DECLS, paste0("(assert ", c(...), ")", collapse = " ")))
  smt_check(v)
}
