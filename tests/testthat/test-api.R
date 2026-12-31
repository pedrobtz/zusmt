test_that("a satisfiable problem is solved and its model returned", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "
    (declare-const x Int)
    (declare-const y Int)
    (assert (> x 3))
    (assert (< x 7))
    (assert (= y (* 2 x)))
  ")

  expect_identical(smt_check(s), "sat")

  m <- smt_model(s)
  expect_named(m, c("x", "y"), ignore.order = TRUE)
  expect_gt(m$x, 3)
  expect_lt(m$x, 7)
  # ignore_attr: model values carry an "exact" attribute, and arithmetic on
  # the right-hand side drops it.
  expect_equal(m$y, 2 * m$x, ignore_attr = TRUE)
})

test_that("an unsatisfiable problem reports unsat and refuses a model", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const z Int) (assert (> z 0)) (assert (< z 0))")

  expect_identical(smt_check(s), "unsat")
  expect_error(smt_model(s), "satisfiable")
})

test_that("rational values keep their exact form alongside the double", {
  s <- smt_solver("QF_LRA")
  smt_assert(s, "(declare-const r Real) (assert (= (* 3.0 r) 1.0))")
  expect_identical(smt_check(s), "sat")

  r <- smt_model(s)$r
  # 1/3 is not representable as a double, which is the whole reason the exact
  # value travels with it.
  expect_equal(r, 1 / 3, ignore_attr = TRUE)
  expect_identical(attr(r, "exact"), "1/3")
})

test_that("booleans come back as logicals", {
  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool) (assert p)")
  expect_identical(smt_check(s), "sat")
  expect_true(smt_model(s)$p)
})

test_that("assertions accumulate across calls", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const n Int)")
  smt_assert(s, "(assert (> n 10))")
  expect_identical(smt_check(s), "sat")

  smt_assert(s, "(assert (< n 5))")
  expect_identical(smt_check(s), "unsat")
})

test_that("push and pop work, since any SMT-LIB command is accepted", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const k Int) (assert (> k 0))")
  smt_assert(s, "(push 1) (assert (< k 0))")
  expect_identical(smt_check(s), "unsat")

  smt_assert(s, "(pop 1)")
  expect_identical(smt_check(s), "sat")
})

test_that("a syntax error becomes an R error rather than printed output", {
  s <- smt_solver("QF_LIA")

  # Unbalanced parentheses: the parser rejects it. The parser's own diagnostic
  # has to arrive *in the condition* -- it used to print to the console and
  # raise a separate, contentless error, which is two half-answers.
  expect_error(smt_assert(s, "(assert (> x"), "syntax error")

  # And nothing may reach the console alongside it.
  expect_silent(try(smt_assert(s, "(assert (> x"), silent = TRUE))
})

test_that("a semantic error becomes an R error too", {
  s <- smt_solver("QF_LIA")
  # Parses, but the symbol was never declared.
  expect_error(smt_assert(s, "(assert (> nope 1))"), "Unknown symbol")
})

test_that("functions of arity > 0 are omitted from the model", {
  s <- smt_solver("QF_UF")
  smt_assert(s, "
    (declare-sort U 0)
    (declare-fun f (U) U)
    (declare-const a U)
    (assert (distinct (f a) a))
  ")
  expect_identical(smt_check(s), "sat")

  m <- smt_model(s)
  expect_true("a" %in% names(m))
  expect_false("f" %in% names(m))
})

test_that("the API rejects things that are not solvers, and bad arguments", {
  expect_error(smt_check(list()), "must come from smt_solver")
  expect_error(smt_solver(42), "single string")
  expect_error(smt_solver("QF_BV"), "unsupported logic")

  s <- smt_solver()
  expect_error(smt_assert(s, c("a", "b")), "single string")
})

test_that("a released solver reports itself and refuses work", {
  s <- smt_solver("QF_UF")
  expect_output(print(s), "QF_UF")

  smt_release(s)
  expect_output(print(s), "released")
  expect_error(smt_check(s), "released")
})

test_that("the model reader survives a collection at every allocation", {
  skip_on_cran()  # gctorture makes this slow

  # Regression test for an unprotected-SEXP bug: model values were collected
  # in a std::vector<SEXP>, which R's garbage collector cannot see, so each
  # one was unprotected from the moment it was stored until the list was
  # built. Sixty declarations put hundreds of allocations in that window.
  #
  # Verified to fail before the fix: under gctorture the list came back
  # holding a CHARSXP -- "cannot have attributes on a CHARSXP" -- which is
  # collected memory handed back as a value. Three declarations were not
  # enough to show it, which is what makes this class of bug dangerous.
  decls <- paste0("(declare-const v", 1:60, " Int)", collapse = " ")
  asserts <- paste0("(assert (= v", 1:60, " ", 1:60, "))", collapse = " ")

  s <- smt_solver("QF_LIA")
  smt_assert(s, paste(decls, asserts))
  expect_identical(smt_check(s), "sat")

  # Restores the step it found, not 0: the gctorture job runs the whole
  # suite at step 100, and resetting it here left every later file untortured
  # (#109).
  old <- gctorture2(1)
  m <- tryCatch(smt_model(s), finally = gctorture2(old))

  expect_identical(names(m), paste0("v", 1:60))
  expect_equal(unname(vapply(m, as.numeric, numeric(1))), as.numeric(1:60))
})

test_that("output from reporting commands reaches the user", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const x Int) (assert (= x 42))")
  expect_identical(smt_check(s), "sat")

  # (get-model), (get-value), (get-info) and (echo) exist to print. Capturing
  # their output to decide about errors and then dropping it made them run and
  # report nothing.
  shown <- capture.output(smt_assert(s, "(get-model)"))
  expect_true(any(grepl("define-fun", shown, fixed = TRUE)))
  expect_true(any(grepl("42", shown, fixed = TRUE)))

  echoed <- capture.output(smt_assert(s, '(echo "hello")'))
  expect_true(any(grepl("hello", echoed, fixed = TRUE)))
})

test_that("a successful command is not mistaken for an error by its own output", {
  s <- smt_solver("QF_LIA")

  # The error oracle used to be a search for "(error" in the transcript, so
  # echoing that text turned a successful command into a failure. The solver
  # now reports errors itself, through notify_formatted().
  expect_silent(out <- capture.output(smt_assert(s, '(echo "(error not really)")')))
  expect_true(any(grepl("(error not really)", out, fixed = TRUE)))

  # And a real error is still an error.
  expect_error(smt_assert(s, "(assert (> nope 1))"), "Unknown symbol")
})

test_that("printing a solver does not solve it", {
  s <- smt_solver("QF_UF")
  # 10 pigeons into 9 holes: ~18s to decide. Printing must not wait for that.
  # The pigeonhole builder is an internal helper taking the handle itself,
  # not the S3 wrapper smt_solver() returns.
  solver_assert_pigeonhole(s$ptr, 9)

  elapsed <- system.time(invisible(capture.output(print(s))))[["elapsed"]]
  expect_lt(elapsed, 2)
})

test_that("a model is refused once the assertions have changed since the check", {
  # OpenSMT keeps the last status when formulas are added, so this used to
  # return x = 1 -- a model violating x > 100 (#29).
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const x Int) (assert (> x 0))")
  expect_identical(smt_check(s), "sat")
  smt_assert(s, "(assert (> x 100))")
  expect_error(smt_model(s), class = "zusmt_stale_result")

  # A fresh check makes it available again, and it is the right one.
  expect_identical(smt_check(s), "sat")
  expect_gt(smt_model(s)$x, 100)
})

test_that("push and pop also make a model stale", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const x Int) (assert (> x 0))")
  expect_identical(smt_check(s), "sat")
  smt_assert(s, "(push 1) (assert (> x 100))")
  expect_error(smt_model(s), "call smt_check\\(\\) again", class = "zusmt_stale_result")

  expect_identical(smt_check(s), "sat")
  smt_assert(s, "(pop 1)")
  expect_error(smt_model(s), class = "zusmt_stale_result")
})

test_that("commands that only read or declare leave the model available", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const x Int) (assert (= x 42))")
  expect_identical(smt_check(s), "sat")
  invisible(capture.output(smt_assert(s, '(get-value (x)) (echo "hi") (get-model)')))
  smt_assert(s, "(declare-const unused Int)")
  expect_equal(smt_model(s)$x, 42, ignore_attr = TRUE)

  # And a (check-sat) sent as text counts as a check.
  smt_assert(s, "(assert (> x 0))")
  invisible(capture.output(smt_assert(s, "(check-sat)")))
  expect_equal(smt_model(s)$x, 42, ignore_attr = TRUE)
})

test_that("a failing script stops at the failing command", {
  # Upstream ran every command and reported the error afterwards, so the
  # (assert (< x 0)) after the error had already been applied and the next
  # check said "unsat" (#29).
  s <- smt_solver("QF_LIA")
  expect_error(
    smt_assert(s, "(declare-const x Int) (assert (> nope 1)) (assert (< x 0))"),
    class = "zusmt_smtlib_error"
  )
  smt_assert(s, "(assert (> x 0))")
  expect_identical(smt_check(s), "sat")
})

test_that("the error names the failing command and what did and did not run", {
  s <- smt_solver("QF_LIA")
  err <- tryCatch(
    smt_assert(s, "(declare-const x Int) (assert (> nope 1)) (assert (< x 0)) (check-sat)"),
    error = identity
  )
  expect_s3_class(err, "zusmt_error")
  expect_match(conditionMessage(err), "Unknown symbol")
  expect_match(conditionMessage(err), "in command 2 of 4 (assert)", fixed = TRUE)
  expect_match(conditionMessage(err), "the commands before it took effect")
  expect_match(conditionMessage(err), "the 2 commands after it were not run")
  expect_identical(conditionCall(err)[[1]], quote(smt_assert))

  # The declaration before the failure is retained, as documented.
  smt_assert(s, "(assert (= x 3))")
  expect_identical(smt_check(s), "sat")
  expect_identical(names(smt_model(s)), "x")
})

test_that("output printed before a failing command is not lost", {
  s <- smt_solver("QF_LIA")
  out <- capture.output(try(smt_assert(s, '(echo "before") (assert (> nope 1))'), silent = TRUE))
  expect_true(any(grepl("before", out, fixed = TRUE)))
})

test_that("deeply nested input is an R error, and the solver survives it", {
  # 100,000 levels overflowed the C stack inside the term builder (#29); R
  # reported "segfault from C stack overflow" at best and died at worst.
  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool)")
  deep <- paste0("(assert ", strrep("(not ", 1e6), "p", strrep(")", 1e6), ")")
  expect_error(smt_assert(s, deep), "nested more than", class = "zusmt_input_too_deep")

  # Nothing ran, and the handle is still usable.
  smt_assert(s, "(assert p)")
  expect_identical(smt_check(s), "sat")

  # Parentheses inside comments, strings and quoted symbols are not structure.
  quoted <- paste0("(declare-const |", strrep("(", 2e4), "| Bool) ; ", strrep("(", 2e4))
  expect_silent(smt_assert(s, quoted))
})

test_that("the nesting cap is exact: limit - 1 and limit run, limit + 1 is refused (#86, #93)", {
  # Read from C (kMaxNesting), not restated; the documentation says 10,000.
  limit <- max_nesting()
  expect_identical(limit, 10000L)

  s <- smt_solver("QF_UF")
  expect_silent(smt_assert(s, nested_info(limit - 1L)))
  expect_silent(smt_assert(s, nested_info(limit)))
  expect_error(smt_assert(s, nested_info(limit + 1L)), "nested more than 10000 levels",
               class = "zusmt_input_too_deep")

  # The refusal ran nothing and left the solver usable.
  smt_assert(s, "(declare-const p Bool) (assert p)")
  expect_identical(smt_check(s), "sat")
})

test_that("the nesting cap reads strings as the lexer does, \\\" and \\\\ included (#101)", {
  # The lexer takes \" as an escaped quote and \\ as an escaped backslash;
  # check_nesting() took both backslashes as plain characters, so it saw a
  # string end, or begin, where the parser did not.
  limit <- max_nesting()
  s <- smt_solver("QF_UF")
  # A string holding an escaped quote, before and after: the deep input
  # between them is code, so the cap sees it.
  escaped <- '(set-info :source "\\"")'
  expect_silent(smt_assert(s, paste(escaped, nested_info(limit), escaped)))
  expect_error(smt_assert(s, paste(escaped, nested_info(limit + 1L), escaped)),
               class = "zusmt_input_too_deep")
  # Parentheses after an escaped quote are inside the string, not structure.
  inside <- function(n) sprintf('(set-info :source "\\"%s") (assert x)', strrep("(", n))
  smt_assert(s, "(declare-const x Bool)")
  expect_silent(smt_assert(s, inside(limit)))
  expect_silent(smt_assert(s, inside(limit + 1L)))
  # Nor do closing ones inside it count against what follows.
  closing <- sprintf('(set-info :source "\\"%s\\"")', strrep(")", 5000))
  expect_silent(smt_assert(s, paste(closing, nested_info(limit))))
  expect_error(smt_assert(s, paste(closing, nested_info(limit + 1L))),
               class = "zusmt_input_too_deep")
  # An escaped backslash then an escaped quote: the string still runs on.
  both <- function(n) sprintf('(set-info :source "\\\\\\"%s") (assert x)', strrep("(", n))
  expect_silent(smt_assert(s, both(limit + 1L)))
  # And an escaped backslash before the closing quote ends the string there.
  ended <- '(set-info :source "a\\\\")'
  expect_silent(smt_assert(s, paste(ended, nested_info(limit))))
  expect_error(smt_assert(s, paste(ended, nested_info(limit + 1L))),
               class = "zusmt_input_too_deep")

  expect_identical(smt_check(s), "sat")
})

test_that("a lone backslash in a string literal is itself, not a crash (#101)", {
  # The lexer had no rule for it, so flex's default rule wrote it to a NULL
  # stream and R crashed (patch rule 27).
  s <- smt_solver("QF_UF")
  out <- capture.output(smt_assert(s, '(echo "a\\b")'))
  expect_identical(out, "a\\b")
  # It escapes nothing: the parentheses after it are inside the string, and
  # the string still ends at the next quote.
  limit <- max_nesting()
  lone <- sprintf('(set-info :source "\\%s")', strrep("(", limit + 1L))
  expect_silent(smt_assert(s, lone))
  expect_error(smt_assert(s, paste('(set-info :source "x\\y")', nested_info(limit + 1L))),
               class = "zusmt_input_too_deep")
  smt_assert(s, "(declare-const p Bool) (assert p)")
  expect_identical(smt_check(s), "sat")
})

test_that("(not ...) at the nesting cap is answered, or refused under ASan; the solver survives (#93)", {
  # Under gcc ASan a level costs about 4 KB of C stack, and 5,000 levels
  # overflowed a 16 MB stack before the guard (#93). A normal build answers.
  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool)")
  res <- tryCatch(
    {
      smt_assert(s, nested_not(max_nesting()))
      smt_check(s)
    },
    zusmt_input_too_deep = function(e) e
  )
  if (address_sanitized()) {
    expect_true(identical(res, "sat") || inherits(res, "zusmt_input_too_deep"))
  } else {
    expect_identical(res, "sat")
  }

  # Either way the solver still works: q is free whatever happened to p.
  smt_assert(s, "(declare-const q Bool) (assert q)")
  expect_identical(smt_check(s), "sat")
})

test_that("on a small C stack the guard raises a classed error, and the solver survives (#93)", {
  # 512 KB, a small thread's stack, of which the guard keeps 256 KB back.
  local_mocked_bindings(stack_budget = function() 512 * 1024)

  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool)")
  # The other side first: shallow input is untouched by the guard.
  smt_assert(s, nested_not(20L))
  expect_identical(smt_check(s), "sat")
  # Deep input within the textual cap is refused in the term builder, with
  # the cap's class and the command named, rather than overflowing.
  err <- expect_error(smt_assert(s, nested_not(max_nesting())), "too deeply for the C stack",
                      class = "zusmt_input_too_deep")
  expect_match(conditionMessage(err), "in command 1 of 1 (assert)", fixed = TRUE)
  expect_identical(conditionCall(err)[[1]], quote(smt_assert))
  smt_assert(s, "(declare-const q Bool) (assert q)")
  expect_identical(smt_check(s), "sat")

  # A deep term from shallow text: the check works, printing the core is
  # refused, and the names (which print nothing deep) still come back.
  chain <- smt_solver("QF_UF", unsat_cores = TRUE)
  smt_assert(chain, define_fun_chain(5000L))
  expect_identical(smt_check(chain), "unsat")
  expect_error(smt_unsat_core(chain), "too deeply for the C stack", class = "zusmt_input_too_deep")
  expect_identical(sort(smt_unsat_core(chain, named_only = TRUE)), c("A", "B"))
  expect_identical(smt_check(chain), "unsat")
})

test_that("the guard straddles kStackReserve: at or below it shallow input is refused, above it runs (#112)", {
  # kStackReserve as documented (256 KB), not read back from C, so a change
  # to the reserve anywhere on the guard's path fails here.
  reserve <- 256 * 1024
  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool)")
  budget <- reserve
  local_mocked_bindings(stack_budget = function() budget)
  for (budget in c(reserve - 1, reserve)) {
    expect_error(smt_assert(s, nested_not(20L)), class = "zusmt_input_too_deep")
  }
  budget <- reserve + 256 * 1024
  expect_silent(smt_assert(s, nested_not(20L)))
  expect_identical(smt_check(s), "sat")
})

test_that("the guard arms with the budget less kStackReserve, and assumes 1 MB when nothing says (#112)", {
  reserve <- 256 * 1024
  expect_identical(stack_usable(reserve - 1), 0)
  expect_identical(stack_usable(reserve), 0)
  expect_identical(stack_usable(reserve + 1), 1)
  expect_identical(stack_usable(8 * 2^20), 8 * 2^20 - reserve)
  expect_identical(stack_usable(-1), 0)
  # R's figure wins whenever R gives one.
  expect_identical(stack_usable(reserve, 2^30), 0)
  # R does not know (NA): the operating system's figure, and where it will
  # not say either, kStackFallback's 1 MB (design.md, "Deep input").
  expect_identical(stack_usable(NA, 2 * 2^20), 2 * 2^20 - reserve)
  expect_identical(stack_usable(NA, 0), 2^20 - reserve)
  # Inf is no bound, clamped to what the address space holds.
  expect_gt(stack_usable(Inf), 2^40)
  expect_true(is.finite(stack_usable(Inf)))
})

test_that("a 20,000-long define-fun chain with an unsat core never crashes (#93)", {
  # Segfaulted in printTerm_ on a plain -O2 build with an 8 MB stack. The core
  # comes back where the stack holds it (Windows' 64 MB) and is refused with
  # the classed error where it does not.
  s <- smt_solver("QF_UF", unsat_cores = TRUE)
  smt_assert(s, define_fun_chain(20000L))
  expect_identical(smt_check(s), "unsat")
  core <- tryCatch(smt_unsat_core(s), zusmt_input_too_deep = function(e) e)
  if (is.character(core)) {
    # Both assertions, each printed whole: 20,000 applications of f.
    expect_setequal(names(core), c("A", "B"))
    expect_identical(lengths(gregexpr("(f ", core, fixed = TRUE)), c(20000L, 20000L))
  } else {
    expect_s3_class(core, "zusmt_input_too_deep")
  }
  expect_identical(sort(smt_unsat_core(s, named_only = TRUE)), c("A", "B"))
})

test_that("where R does not know the stack, the guard asks the operating system (#93)", {
  # The OS figure is what is left of this thread's stack: it agrees with R's
  # where R gives one, and it shrinks as R recurses by what R says it used.
  here <- function() c(os = os_stack_remaining(), r = stack_budget())
  # Through lapply(), so each level is a C frame whatever the R evaluator does.
  deeper <- function(n) if (n == 0L) here() else lapply(1L, function(i) deeper(n - 1L))[[1L]]
  top <- here()
  low <- deeper(50L)
  expect_gt(top[["os"]], 0)
  expect_gt(top[["os"]] - low[["os"]], 0)
  if (!is.na(top[["r"]])) {
    expect_gt(top[["os"]], top[["r"]] / 2)
    expect_lt(top[["os"]], top[["r"]] * 2)
    used_r <- top[["r"]] - low[["r"]]
    expect_lt(abs((top[["os"]] - low[["os"]]) - used_r), 0.1 * used_r + 16 * 1024)
  }

  # With NA from R, the OS figure bounds the guard: deep input is still
  # answered on a normal build, and the deep core still never crashes.
  local_mocked_bindings(stack_budget = function() NA_real_)
  s <- smt_solver("QF_UF")
  smt_assert(s, "(declare-const p Bool)")
  smt_assert(s, nested_not(100L))
  expect_identical(smt_check(s), "sat")
  chain <- smt_solver("QF_UF", unsat_cores = TRUE)
  smt_assert(chain, define_fun_chain(20000L))
  expect_identical(smt_check(chain), "unsat")
  core <- tryCatch(smt_unsat_core(chain), zusmt_input_too_deep = function(e) e)
  expect_true(is.character(core) || inherits(core, "zusmt_input_too_deep"))
})

test_that("lexer errors are raised with their text, and print nothing", {
  # The lexer's two error rules printed with Rprintf, which the capture cannot
  # see, and raised a contentless "SMT-LIB syntax error" (#29).
  s <- smt_solver("QF_LIA")
  expect_silent(try(smt_assert(s, "(assert {x})"), silent = TRUE))
  expect_error(smt_assert(s, "(assert {x})"), "near \\{", class = "zusmt_syntax_error")

  expect_silent(try(smt_assert(s, "(declare-const |a\\b| Int)"), silent = TRUE))
  expect_error(smt_assert(s, "(declare-const |a\\b| Int)"), "not allowed inside",
               class = "zusmt_syntax_error")
})

test_that("a re-declared constant appears once in the model", {
  s <- smt_solver("QF_LIA")
  smt_assert(s, "(declare-const x Int) (declare-const x Int) (assert (> x 0))")
  expect_identical(smt_check(s), "sat")
  expect_identical(names(smt_model(s)), "x")
})
# trial b
