#' @section Boolean satisfiability:
#'
#' The `sat_*` functions, joined from 'zusat' 0.1.0, solve Boolean
#' satisfiability problems with the bundled 'CaDiCaL' solver. They are a set
#' of their own, not a mode of [smt_solver()]: a SAT solver handle is not an
#' SMT one, and neither is accepted by the other's functions.
#'
#' @section Getting started with SAT:
#'
#' A formula is a list of clauses; a clause is a numeric vector of literals in
#' DIMACS convention, where `i` means "variable *i* is true" and `-i` its
#' negation. No terminating zero is needed.
#'
#' ```r
#' sat_solve(list(c(1, 2), c(-1, 2)))
#' ```
#'
#' The result is a data frame of `variable` and `value`, with the outcome in
#' an attribute that [sat_status()] reads. It keeps that shape whether or not
#' the formula was satisfiable, so you can index it without branching first.
#'
#' @section Modelling a problem as SAT:
#'
#' The API is small. Turning a question into clauses is where the work is, and
#' where mistakes produce a confident wrong answer rather than an error. The
#' article *Modelling a problem as SAT* works an example through end to end.
#'
#' @section The SAT functions:
#'
#' \describe{
#'   \item{Solving}{[sat_solve()] for a formula or a solver, [sat_solver()]
#'     and [sat_add()] to build one up incrementally, [sat_solutions()] to
#'     enumerate more than one model.}
#'   \item{Cardinality}{[sat_at_most()], [sat_at_least()] and [sat_exactly()]
#'     encode "at most k of these", which CNF cannot state directly and most
#'     real models need. [sat_reserve()] claims your variable range before
#'     their auxiliary variables are allocated.}
#'   \item{Steering}{Assumptions via [sat_solve()], a one-shot clause via
#'     [sat_constrain()], resource limits via [sat_limit()], and
#'     [sat_fixed()] for what the solver has already proved.}
#'   \item{Proofs}{[sat_trace_proof()] records a DRAT or LRAT derivation, so
#'     an unsatisfiability claim can be checked by a tool that trusts neither
#'     CaDiCaL nor this package.}
#'   \item{Files}{[read_dimacs()] and [write_dimacs()], the format every
#'     solver and benchmark set speaks.}
#' }
#'
#' @section Two things that bite in SAT:
#'
#' `"unknown"` is not a weaker `"unsat"`. It means the solver stopped inside a
#' limit set by [sat_limit()] without deciding, and the question is still
#' open.
#'
#' Enumeration stops at `limit`, and a truncated result looks exactly like an
#' exhaustive one. [sat_complete()] is how you tell them apart.
#'
#' @keywords internal
"_PACKAGE"

## usethis namespace: start
#' @importFrom stats setNames
#' @importFrom utils head
#' @useDynLib zusmt, .registration = TRUE
## usethis namespace: end
NULL
