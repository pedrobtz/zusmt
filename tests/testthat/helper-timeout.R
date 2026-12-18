# Pigeonhole is the standard hard-but-small instance: n+1 pigeons into n
# holes is unsatisfiable and takes resolution exponential time, so a solver
# with no bound sits on it. 12-into-11 takes about two minutes here
# unbounded, which is what makes the bounded case meaningful -- a test that
# timed out a problem the solver would have finished anyway proves nothing.
hard_solve <- function() {
  s <- solver_new("QF_UF")
  solver_assert_pigeonhole(s, 11)
  s
}
