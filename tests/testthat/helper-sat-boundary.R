# The SAT entry points as test-sat-boundary.R calls them. They take what the
# R layer passes: a batch of clauses with an optional auxiliary range (#103),
# and a solve with an optional constraint and limits for that solve alone
# (#104). These two wrap the common case. They live here, not in the test
# file, because devtools::test(shuffle = TRUE) reorders a file's top-level
# expressions, so a test can run before a definition beside it.
add_clause_c <- function(s, lits) .Call(zusat_add_clauses, s, list(lits), NULL)
solve_c <- function(s, assumptions) .Call(zusat_solve, s, assumptions, NULL, NULL)
