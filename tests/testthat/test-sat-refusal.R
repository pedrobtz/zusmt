# What a solver does after CaDiCaL refuses a call part-way through (#99), and
# the options that make it refuse literals the package accepts (#102).

test_that("a solver CaDiCaL refused mid-clause is unusable, never wrong (#99)", {
  # Each of these options makes CaDiCaL check the literals of a clause one
  # at a time, so the first literal is in its open clause when the second
  # is refused. Every route has to end in a classed refusal, never in an
  # answer: {2} and {-2} together are unsatisfiable.
  triggers <- list(
    factor = list(c(factor = 1), function(s) sat_reserve(s, 3), c(-1, 5)),
    factorcheck = list(
      c(factorcheck = 2),
      function(s) sat_reserve(s, 3),
      c(-1, 5)
    )
  )
  for (name in names(triggers)) {
    t <- triggers[[name]]
    s <- sat_solver()
    for (opt in names(t[[1]])) set_option_unchecked(s, opt, t[[1]][[opt]])
    t[[2]](s)
    expect_cadical_refusal(sat_add(s, t[[3]]), info = name)
    expect_error(sat_add(s, 2), class = "zusmt_sat_unusable", info = name)
    expect_error(sat_solve(s), class = "zusmt_sat_unusable", info = name)
    expect_error(sat_n_vars(s), class = "zusmt_sat_unusable", info = name)
  }
})

test_that("a refusal inside a batch or an encoding leaves the solver unusable (#99)", {
  s <- sat_solver()
  set_option_unchecked(s, "factorcheck", 2)
  sat_reserve(s, 3)
  # the batch is refused at its second clause, after its first was added
  expect_cadical_refusal(sat_add(s, list(-3, c(1, 5))))
  expect_error(sat_add(s, integer()), class = "zusmt_sat_unusable")
  expect_error(sat_solve(s), class = "zusmt_sat_unusable")

  s <- sat_solver()
  set_option_unchecked(s, "factorcheck", 2)
  sat_reserve(s, 4)
  # the sequential encoding's auxiliaries are above the declared range
  expect_cadical_refusal(sat_at_most(s, 1:4, 1, "sequential"))
  expect_error(sat_add(s, 1), class = "zusmt_sat_unusable")
})

test_that("an unusable solver says so when printed, and is still collected (#99)", {
  s <- sat_solver()
  set_option_unchecked(s, "factorcheck", 2)
  expect_cadical_refusal(sat_add(s, c(1, 2)))
  expect_output(print(s), "unusable")
  rm(s)
  expect_no_error(gc())
})

test_that("a traced solver that became unusable still closes its proof file (#99)", {
  path <- tempfile(fileext = ".drat")
  s <- sat_solver()
  set_option_unchecked(s, "factorcheck", 2)
  sat_trace_proof(s, path)
  expect_cadical_refusal(sat_add(s, c(1, 2)))
  expect_error(sat_close_proof(s), class = "zusmt_sat_unusable")
  rm(s)
  gc()
  # closed by the finalizer: removable everywhere, Windows included
  expect_true(file.remove(path))
})

test_that("options that make CaDiCaL refuse accepted literals cannot be set (#102)", {
  for (name in c("factor", "factorcheck", "checkfrozen")) {
    s <- sat_solver()
    before <- sat_option(s, name)
    expect_error(
      sat_option(s, name, 1),
      class = "zusmt_sat_unsupported_option",
      info = name
    )
    expect_identical(sat_option(s, name), before, info = name)
  }
  # the other options are unaffected
  s <- sat_solver()
  expect_identical(sat_option(s, "elim", 0), 0L)
})

test_that("a cardinality encoding solves after factor is refused (#102)", {
  s <- sat_solver()
  expect_error(sat_option(s, "factor", 1), class = "zusmt_sat_unsupported_option")
  sat_reserve(s, 12)
  sat_at_most(s, 1:12, 1, "pairwise")
  sat_simplify(s)
  # no extension variables: the count is the user's, and every one has a value
  expect_identical(sat_n_vars(s), 12L)
  sol <- sat_solve(s)
  expect_identical(sat_status(sol), "sat")
  expect_lte(sum(sat_value(s, 1:12)), 1L)

  s <- sat_solver()
  expect_error(sat_option(s, "factor", 1), class = "zusmt_sat_unsupported_option")
  sat_reserve(s, 12)
  sat_at_most(s, 1:12, 2, "sequential")
  sat_simplify(s)
  sols <- sat_solutions(s, vars = 1:12, limit = Inf)
  expect_true(sat_complete(sols))
  # 1 + 12 + choose(12, 2) ways to pick at most two of twelve
  expect_identical(sat_n_solutions(sols), 1L + 12L + 66L)
})
