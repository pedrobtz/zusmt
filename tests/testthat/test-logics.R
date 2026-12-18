# Every logic the package advertises must actually solve, not merely be
# accepted by smt_solver(). The supported list in check_logic_supported() and
# the list documented in ?smt_solver are a promise; this is what checks it.

test_that("every advertised logic decides both a sat and an unsat problem", {
  for (logic in names(logic_probes)) {
    probes <- logic_probes[[logic]]

    s <- smt_solver(logic)
    smt_assert(s, probes$sat)
    expect_identical(smt_check(s), "sat", info = logic)

    u <- smt_solver(logic)
    smt_assert(u, probes$unsat)
    expect_identical(smt_check(u), "unsat", info = logic)
  }
})

test_that("every logic the package supports has a probe here", {
  # smt_logics() reads the C++ array that check_logic_supported() gates on, so
  # this compares the probes against the package's own answer rather than
  # against a second copy of the list in this file. Add a logic to that array
  # and this fails until it has a sat and an unsat probe.
  expect_setequal(names(logic_probes), smt_logics())

  # And each is genuinely accepted -- a weaker claim, but it catches a typo in
  # the array that the probes would otherwise mask.
  for (logic in smt_logics()) {
    expect_s3_class(smt_solver(logic), "zusmt_solver")
  }
})
