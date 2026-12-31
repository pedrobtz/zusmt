# Deep input on a small real C stack, in a child process (#96). The guard of
# #93 covered the functions that build and print terms; these inputs reach the
# rest of the solver's recursion, which crashed R before patch rules 20 to 26.
# Each runs under `ulimit -s 1024`, where the unfixed build died.

test_that("a define-fun chain too deep for a 1 MB stack is decided, and the handle answers again (#96)", {
  skip_small_stack()
  # Egraph::declareTermRecursively recursed once per level in smt_check():
  # 12,500 levels crashed under 1 MB, 104,000 under 8 MB. The text is three
  # levels deep, so the nesting cap cannot see it.
  child <- run_with_small_stack(c(
    "for (d in c(20000L, 150000L)) {",
    "  s <- smt_solver('QF_UF')",
    "  smt_assert(s, '(declare-sort U 0) (declare-fun g (U) U) (declare-const x U) (declare-const y U)')",
    "  smt_assert(s, paste0(sprintf('(define-fun f%d () U (g %s))', seq_len(d),",
    "                               c('x', paste0('f', seq_len(d - 1L)))), collapse = '\\n'))",
    "  smt_assert(s, sprintf('(assert (= y f%d))', d))",
    "  first <- smt_check(s)",
    "  smt_assert(s, sprintf('(assert (distinct y f%d))', d))",
    "  cat('chain', d, first, smt_check(s), '\\n')",
    "}"
  ))
  expect_identical(child$status, 0L, info = paste(child$output, collapse = "\n"))
  expect_true("chain 20000 sat unsat " %in% child$output, info = paste(child$output, collapse = "\n"))
  expect_true("chain 150000 sat unsat " %in% child$output, info = paste(child$output, collapse = "\n"))
})

test_that("an option or info value at the nesting cap is read back whole on a 1 MB stack (#96)", {
  skip_small_stack()
  # ConfValue::toString() recursed with a larger frame than the guarded
  # constructor, so (get-option) crashed one level past what (set-option)
  # accepted: 2,799 levels under 1 MB. Every ConfValue walk is iterative now,
  # so any value within the cap comes back, and its copies and its destructor
  # do not recurse either.
  limit <- max_nesting()
  child <- run_with_small_stack(c(
    sprintf("for (n in c(2799L, %dL)) {", limit - 1L),
    "  s <- smt_solver('QF_UF')",
    "  value <- paste0(strrep('(', n), 'a', strrep(')', n))",
    "  printed <- paste0(strrep('( ', n), 'a ', strrep(') ', n - 1L), ')')",
    "  smt_assert(s, paste0('(set-option :zz ', value, ')'))",
    "  smt_assert(s, paste0('(set-info :zz ', value, ')'))",
    "  option <- capture.output(smt_assert(s, '(get-option :zz)'))",
    "  info <- capture.output(smt_assert(s, '(get-info :zz)'))",
    "  smt_assert(s, '(declare-const p Bool) (assert p)')",
    "  first <- smt_check(s)",
    "  smt_assert(s, '(assert (not p))')",
    "  cat('value', n, identical(option, printed), identical(info, paste(':zz', printed)),",
    "      first, smt_check(s), '\\n')",
    "  smt_release(s)",
    "}",
    "invisible(gc())",
    "cat('freed\\n')"
  ))
  expect_identical(child$status, 0L, info = paste(child$output, collapse = "\n"))
  expect_true("value 2799 TRUE TRUE sat unsat " %in% child$output,
              info = paste(child$output, collapse = "\n"))
  expect_true(sprintf("value %d TRUE TRUE sat unsat ", limit - 1L) %in% child$output,
              info = paste(child$output, collapse = "\n"))
  expect_true("freed" %in% child$output)
})

test_that("(get-value) of a term too deep for a 1 MB stack is refused, not a crash (#96)", {
  skip_small_stack()
  # Model::evaluate recursed once per level of the term before anything was
  # printed. It is iterative now; printing the term is what the guard refuses.
  child <- run_with_small_stack(c(
    "d <- 20000L",
    "s <- smt_solver('QF_UF')",
    "smt_assert(s, '(declare-const p Bool) (declare-const q Bool)')",
    "smt_assert(s, paste(c('(define-fun g0 () Bool p)',",
    "  sprintf('(define-fun g%d () Bool (not (and q g%d)))', seq_len(d), seq_len(d) - 1L)), collapse = '\\n'))",
    "smt_assert(s, sprintf('(assert g%d)', d))",
    "first <- smt_check(s)",
    "value <- tryCatch(capture.output(smt_assert(s, sprintf('(get-value (g%d))', d))),",
    "                  zusmt_input_too_deep = function(e) 'too deep')",
    "smt_assert(s, '(assert (not p)) (assert p)')",
    "cat('value', first, value, smt_check(s), '\\n')"
  ))
  expect_identical(child$status, 0L, info = paste(child$output, collapse = "\n"))
  # Printed or refused, as the stack allows; either way the handle answers.
  expect_true(any(grepl("^value sat .+ unsat $", child$output)),
              info = paste(child$output, collapse = "\n"))
})
