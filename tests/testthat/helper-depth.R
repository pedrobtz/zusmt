# Inputs of an exact nesting depth, for the nesting cap and the C stack guard
# (#93). Depth counts parentheses, as check_nesting() in src/solver.cc does.

# (set-info :zusmt-depth ((...(a)...))) nests exactly `depth` levels: the
# command is one, the s-expression the rest. Reaches ConfValue, which rule 18
# guards, and nothing that changes the assertions.
nested_info <- function(depth) {
  inner <- depth - 1L
  paste0("(set-info :zusmt-depth ", strrep("(", inner), "a", strrep(")", inner), ")")
}

# (assert (not (not ... p))) nesting exactly `depth` levels, over a declared
# Boolean `p`. The term builder folds double negations, so the term is small
# however deep the text: what is deep is the parse.
nested_not <- function(depth) {
  inner <- depth - 1L
  paste0("(assert ", strrep("(not ", inner), "p", strrep(")", inner), ")")
}

# A term `n` levels deep from text three levels deep: g_i is (f g_(i-1)), and
# the named assertions A and B contradict each other over g_n. No textual cap
# can see the depth; printing the term (an unsat core) walks all of it.
define_fun_chain <- function(n) {
  paste(
    c(
      "(declare-sort U 0) (declare-fun f (U) U) (declare-const a U)",
      "(define-fun g0 () U a)",
      sprintf("(define-fun g%d () U (f g%d))", seq_len(n), seq_len(n) - 1L),
      sprintf("(assert (! (= a g%d) :named A))", n),
      sprintf("(assert (! (distinct a g%d) :named B))", n)
    ),
    collapse = "\n"
  )
}
