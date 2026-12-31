# zusmt: Satisfiability Modulo Theories and Boolean Satisfiability with 'OpenSMT' and 'CaDiCaL'

Solve satisfiability modulo theories (SMT) problems using the bundled
'OpenSMT' solver, described in Hyvärinen, Marescotti, Alt and Sharygina
(2016)
[doi:10.1007/978-3-319-40970-2_35](https://doi.org/10.1007/978-3-319-40970-2_35)
. Problems are written in the SMT-LIB standard language and answers come
back as 'R' values, with model values carrying the solver's exact
rational alongside the double. Supported theories include uninterpreted
functions, linear integer and real arithmetic and their combinations,
difference logic, and arrays. Also solves Boolean satisfiability (SAT)
problems with the bundled 'CaDiCaL' solver, a conflict-driven clause
learning solver, with incremental solving, solving under assumptions,
enumeration of models, cardinality constraints, and proofs of
unsatisfiability in the deletion resolution asymmetric tautology (DRAT)
and linear resolution asymmetric tautology (LRAT) formats. Formulas are
read and written in the conjunctive normal form format of the Center for
Discrete Mathematics and Theoretical Computer Science (DIMACS). Both
solvers are compiled into the package, so no separately installed solver
binary is required.

## Boolean satisfiability

The `sat_*` functions, joined from 'zusat' 0.1.0, solve Boolean
satisfiability problems with the bundled 'CaDiCaL' solver. They are a
set of their own, not a mode of
[`smt_solver()`](https://pedrobtz.github.io/zusmt/reference/smt_solver.md):
a SAT solver handle is not an SMT one, and neither is accepted by the
other's functions.

## Getting started with SAT

A formula is a list of clauses; a clause is a numeric vector of literals
in DIMACS convention, where `i` means "variable *i* is true" and `-i`
its negation. No terminating zero is needed.

    sat_solve(list(c(1, 2), c(-1, 2)))

The result is a data frame of `variable` and `value`, with the outcome
in an attribute that
[`sat_status()`](https://pedrobtz.github.io/zusmt/reference/sat_status.md)
reads. It keeps that shape whether or not the formula was satisfiable,
so you can index it without branching first.

## Modelling a problem as SAT

The API is small. Turning a question into clauses is where the work is,
and where mistakes produce a confident wrong answer rather than an
error. The article *Modelling a problem as SAT* works an example through
end to end.

## The SAT functions

- Solving:

  [`sat_solve()`](https://pedrobtz.github.io/zusmt/reference/sat_solve.md)
  for a formula or a solver,
  [`sat_solver()`](https://pedrobtz.github.io/zusmt/reference/sat_solver.md)
  and
  [`sat_add()`](https://pedrobtz.github.io/zusmt/reference/sat_add.md)
  to build one up incrementally,
  [`sat_solutions()`](https://pedrobtz.github.io/zusmt/reference/sat_solutions.md)
  to enumerate more than one model.

- Cardinality:

  [`sat_at_most()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md),
  [`sat_at_least()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md)
  and
  [`sat_exactly()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md)
  encode "at most k of these", which CNF cannot state directly and most
  real models need.
  [`sat_reserve()`](https://pedrobtz.github.io/zusmt/reference/sat_reserve.md)
  claims your variable range before their auxiliary variables are
  allocated.

- Steering:

  Assumptions via
  [`sat_solve()`](https://pedrobtz.github.io/zusmt/reference/sat_solve.md),
  a one-shot clause via
  [`sat_constrain()`](https://pedrobtz.github.io/zusmt/reference/sat_constrain.md),
  resource limits via
  [`sat_limit()`](https://pedrobtz.github.io/zusmt/reference/sat_limit.md),
  and
  [`sat_fixed()`](https://pedrobtz.github.io/zusmt/reference/sat_fixed.md)
  for what the solver has already proved.

- Proofs:

  [`sat_trace_proof()`](https://pedrobtz.github.io/zusmt/reference/sat_trace_proof.md)
  records a DRAT or LRAT derivation, so an unsatisfiability claim can be
  checked by a tool that trusts neither CaDiCaL nor this package.

- Files:

  [`read_dimacs()`](https://pedrobtz.github.io/zusmt/reference/read_dimacs.md)
  and
  [`write_dimacs()`](https://pedrobtz.github.io/zusmt/reference/write_dimacs.md),
  the format every solver and benchmark set speaks.

## Two things that bite in SAT

`"unknown"` is not a weaker `"unsat"`. It means the solver stopped
inside a limit set by
[`sat_limit()`](https://pedrobtz.github.io/zusmt/reference/sat_limit.md)
without deciding, and the question is still open.

Enumeration stops at `limit`, and a truncated result looks exactly like
an exhaustive one.
[`sat_complete()`](https://pedrobtz.github.io/zusmt/reference/sat_n_solutions.md)
is how you tell them apart.

## See also

Useful links:

- <https://pedrobtz.github.io/zusmt/>

- Report bugs at <https://github.com/pedrobtz/zusmt/issues>

## Author

**Maintainer**: Pedro Baltazar <pedrobtz@gmail.com> \[copyright holder\]

Authors:

- Pedro Baltazar <pedrobtz@gmail.com> \[copyright holder\]

Other contributors:

- OpenSMT authors (bundled OpenSMT sources; see inst/COPYRIGHTS)
  \[contributor, copyright holder\]

- Armin Biere (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Mathias Fleury (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Katalin Fazekas (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Nils Froleyks (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Florian Pollitt (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Tobias Faller (Author of the bundled CaDiCaL solver) \[copyright
  holder\]

- Emil Landbeck (Author of the bundled CaDiCaL solver) \[copyright
  holder\]
