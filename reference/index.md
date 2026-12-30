# Package index

## SMT solving

Create a solver, give it a problem in SMT-LIB2, and ask for an answer.

- [`smt_solver()`](https://pedrobtz.github.io/zusmt/reference/smt_solver.md)
  : Create a solver
- [`smt_assert()`](https://pedrobtz.github.io/zusmt/reference/smt_assert.md)
  : Send SMT-LIB input to a solver
- [`smt_check()`](https://pedrobtz.github.io/zusmt/reference/smt_check.md)
  : Check satisfiability
- [`smt_model()`](https://pedrobtz.github.io/zusmt/reference/smt_model.md)
  : The model of a satisfiable problem
- [`smt_unsat_core()`](https://pedrobtz.github.io/zusmt/reference/smt_unsat_core.md)
  : The unsat core of an unsatisfiable problem
- [`smt_interpolant()`](https://pedrobtz.github.io/zusmt/reference/smt_interpolant.md)
  : A Craig interpolant between two groups of assertions
- [`print(`*`<zusmt_solver>`*`)`](https://pedrobtz.github.io/zusmt/reference/print.zusmt_solver.md)
  : Print a solver

## Housekeeping

What the package supports, and how to free a solver before R does.

- [`smt_logics()`](https://pedrobtz.github.io/zusmt/reference/smt_logics.md)
  : The logics this package supports
- [`smt_release()`](https://pedrobtz.github.io/zusmt/reference/smt_release.md)
  : Release a solver
- [`smt_toolchain()`](https://pedrobtz.github.io/zusmt/reference/smt_toolchain.md)
  : Report the toolchain the package was compiled with

## SAT solving

Boolean satisfiability with the bundled CaDiCaL: solve a formula
directly, or build one up incrementally.

- [`sat_solver()`](https://pedrobtz.github.io/zusmt/reference/sat_solver.md)
  : Create a CaDiCaL solver
- [`sat_add()`](https://pedrobtz.github.io/zusmt/reference/sat_add.md) :
  Add clauses to a solver
- [`sat_solve()`](https://pedrobtz.github.io/zusmt/reference/sat_solve.md)
  : Solve a formula
- [`sat_solutions()`](https://pedrobtz.github.io/zusmt/reference/sat_solutions.md)
  : Enumerate satisfying assignments

## Reading SAT results

The outcome of a solve, and the model behind it.

- [`sat_status()`](https://pedrobtz.github.io/zusmt/reference/sat_status.md)
  [`sat_is_sat()`](https://pedrobtz.github.io/zusmt/reference/sat_status.md)
  : The outcome of a solve
- [`sat_assignment()`](https://pedrobtz.github.io/zusmt/reference/sat_assignment.md)
  : A solution as a named logical vector
- [`sat_value()`](https://pedrobtz.github.io/zusmt/reference/sat_value.md)
  : Read variable assignments directly from a solver
- [`sat_n_solutions()`](https://pedrobtz.github.io/zusmt/reference/sat_n_solutions.md)
  [`sat_complete()`](https://pedrobtz.github.io/zusmt/reference/sat_n_solutions.md)
  : Number of solutions found, and whether that is all of them
- [`zusmt_sat_solution`](https://pedrobtz.github.io/zusmt/reference/zusmt_sat_solution.md)
  : The result of a solve
- [`zusmt_sat_solutions`](https://pedrobtz.github.io/zusmt/reference/zusmt_sat_solutions.md)
  : The result of an enumeration

## Cardinality constraints

At most, at least, or exactly k of a set of literals – the constraints
most real models are built from.

- [`sat_at_most()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md)
  [`sat_at_least()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md)
  [`sat_exactly()`](https://pedrobtz.github.io/zusmt/reference/cardinality.md)
  : Cardinality constraints
- [`sat_reserve()`](https://pedrobtz.github.io/zusmt/reference/sat_reserve.md)
  : Reserve variable numbers before adding cardinality constraints

## Steering the search

Assumptions, temporary constraints, resource limits and what the solver
has already proved.

- [`sat_failed()`](https://pedrobtz.github.io/zusmt/reference/sat_failed.md)
  : Which assumptions caused unsatisfiability
- [`sat_limit()`](https://pedrobtz.github.io/zusmt/reference/sat_limit.md)
  : Bound how hard a solve may work
- [`sat_constrain()`](https://pedrobtz.github.io/zusmt/reference/sat_constrain.md)
  : Add a clause that holds for one solve only
- [`sat_constraint_failed()`](https://pedrobtz.github.io/zusmt/reference/sat_constraint_failed.md)
  : Did the constraint cause unsatisfiability?
- [`sat_fixed()`](https://pedrobtz.github.io/zusmt/reference/sat_fixed.md)
  : Literals the solver has proved outright
- [`sat_simplify()`](https://pedrobtz.github.io/zusmt/reference/sat_simplify.md)
  : Simplify a formula without solving it
- [`sat_option()`](https://pedrobtz.github.io/zusmt/reference/sat_option.md)
  : Get or set a CaDiCaL option

## SAT proofs

Make an unsatisfiability claim checkable by an independent tool.

- [`sat_trace_proof()`](https://pedrobtz.github.io/zusmt/reference/sat_trace_proof.md)
  : Record a proof of unsatisfiability
- [`sat_close_proof()`](https://pedrobtz.github.io/zusmt/reference/sat_close_proof.md)
  : Finish writing a proof
- [`sat_is_tracing()`](https://pedrobtz.github.io/zusmt/reference/sat_is_tracing.md)
  : Is this solver recording a proof?
- [`sat_conclude()`](https://pedrobtz.github.io/zusmt/reference/sat_conclude.md)
  : Write the concluding proof step

## DIMACS files and SAT metadata

- [`read_dimacs()`](https://pedrobtz.github.io/zusmt/reference/read_dimacs.md)
  : Read a formula from a DIMACS CNF file
- [`write_dimacs()`](https://pedrobtz.github.io/zusmt/reference/write_dimacs.md)
  : Write a formula to a DIMACS CNF file
- [`sat_n_vars()`](https://pedrobtz.github.io/zusmt/reference/sat_n_vars.md)
  [`sat_n_clauses()`](https://pedrobtz.github.io/zusmt/reference/sat_n_vars.md)
  : Size of the formula a solver holds
- [`sat_signature()`](https://pedrobtz.github.io/zusmt/reference/sat_signature.md)
  : Version of the bundled CaDiCaL
