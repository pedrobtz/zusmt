#' Create a solver
#'
#' Creates a solver for one of the SMT-LIB logics, ready to be given assertions
#' with [smt_assert()]. The solver holds state: assertions accumulate until the
#' handle is released or garbage collected.
#'
#' @param logic An SMT-LIB logic name; [smt_logics()] returns the ones this
#'   package supports. They cover uninterpreted functions, linear integer and
#'   real arithmetic, their combinations, difference logic and arrays.
#'
#'   The difference logics, `QF_IDL` and `QF_RDL`, accept only comparisons of
#'   the form `(op (- x y) c)`, `(op x c)` or `(op x y)`, where `x` and `y`
#'   are constants and `c` a number, together with `distinct` and arithmetic
#'   `ite` terms that reduce to those. Any other arithmetic -- a sum of two
#'   variables, a coefficient other than 1 -- is refused by [smt_assert()]
#'   with an error of class `zusmt_unsupported_input`; use `QF_LIA` or
#'   `QF_LRA` for it.
#' @param unsat_cores Whether to record enough of the search to report an
#'   unsat core with [smt_unsat_core()]. Costs time and memory on every solve,
#'   so it is off by default.
#' @param interpolants Whether to enable Craig interpolation, for
#'   [smt_interpolant()].
#'
#'   This changes how integer problems are solved, not only what is recorded:
#'   OpenSMT stops deriving cuts from its proofs, which it cannot interpolate,
#'   so a `QF_LIA` problem decided instantly without interpolation may not
#'   terminate with it. Pass a `timeout` to [smt_check()] on such solvers.
#' @return A solver handle, to be passed to the other `smt_*()` functions.
#'
#'   `unsat_cores` and `interpolants` are arguments here, rather than options
#'   to set later with [smt_assert()], because the solver decides whether to
#'   record a proof when it is built. Setting them afterwards cannot work, and
#'   the solver rejects the attempt.
#'
#'   Each solver holds memory in the bundled C++ library -- on the order of
#'   100 KB even when empty -- that R's garbage collector does not see, so a
#'   loop creating many solvers can accumulate far more than R's own memory
#'   use suggests. Call [smt_release()] on each one when it is done.
#' @seealso [smt_assert()], [smt_check()], [smt_model()], [smt_unsat_core()],
#'   [smt_interpolant()]
#' @export
#' @examples
#' s <- smt_solver("QF_LIA")
#' smt_assert(s, "(declare-const x Int) (assert (> x 3))")
#' smt_check(s)
smt_solver <- function(logic = "QF_UF", unsat_cores = FALSE,
                       interpolants = FALSE) {
  if (!is.character(logic) || length(logic) != 1L) {
    stop("`logic` must be a single string", call. = FALSE)
  }
  structure(
    list(
      ptr = .Call(C_solver_new, logic, unsat_cores, interpolants, stack_budget()),
      logic = logic
    ),
    class = "zusmt_solver"
  )
}

#' The unsat core of an unsatisfiable problem
#'
#' The subset of the assertions that is already unsatisfiable on its own --
#' the solver's explanation of why the answer was `"unsat"`.
#'
#' Requires a solver created with `smt_solver(unsat_cores = TRUE)`: whether a
#' proof is recorded is fixed when the solver is built, so it cannot be turned
#' on after the fact.
#'
#' @param solver A solver from [smt_solver()], created with
#'   `unsat_cores = TRUE`, on which [smt_check()] has returned `"unsat"` --
#'   and to which nothing has been asserted since: a core is refused with an
#'   error of class `zusmt_stale_result` once the assertions have changed.
#' @param named_only Whether to report only assertions named with
#'   `(! ... :named n)`, which is what SMT-LIB means by an unsat core and what
#'   the `(get-unsat-core)` command returns. `FALSE`, the default, reports the
#'   core's assertions whether or not they were named -- an SMT-LIB-conformant
#'   core of a script that names nothing is empty, which is rarely the answer
#'   an R caller wants.
#' @return A character vector of assertions in the solver's own printed form,
#'   or of names when `named_only = TRUE`. If any assertion in the core was
#'   named, the names come back as the vector's `names()`.
#'
#'   A term built deep through `define-fun`, deeper than the C stack can
#'   print, is refused with an error of class `zusmt_input_too_deep`;
#'   `named_only = TRUE` still works for it.
#' @seealso [smt_solver()], [smt_check()]
#' @export
#' @examples
#' s <- smt_solver("QF_LIA", unsat_cores = TRUE)
#' smt_assert(s, "
#'   (declare-const x Int)
#'   (assert (! (> x 5) :named lower))
#'   (assert (! (< x 3) :named upper))
#'   (assert (! (= x 4) :named unrelated))
#' ")
#' smt_check(s)
#' smt_unsat_core(s)
#' smt_unsat_core(s, named_only = TRUE)
smt_unsat_core <- function(solver, named_only = FALSE) {
  check_solver(solver)
  .Call(C_solver_unsat_core, solver$ptr, named_only, stack_budget())
}

#' The logics this package supports
#'
#' The supported set is defined once, in the C++ layer, and read from there —
#' so this function, the solver's own check and the package's tests cannot
#' disagree about it.
#'
#' @return A character vector of SMT-LIB logic names accepted by
#'   [smt_solver()].
#' @export
#' @examples
#' smt_logics()
smt_logics <- function() {
  .Call(C_supported_logics)
}

#' Send SMT-LIB input to a solver
#'
#' Runs SMT-LIB2 text through the bundled solver. Despite the name, any
#' SMT-LIB2 commands are accepted, not only `assert` — declarations, `push` and
#' `pop`, options, and so on — because the package is a front end to the
#' solver's own language rather than a curated subset of it.
#'
#' Use [smt_check()] rather than a `(check-sat)` command: it returns the result
#' to R instead of printing it.
#'
#' @section Errors:
#' The commands in `text` run in order, and the first that fails stops the
#' script: the commands before it have taken effect, the ones after it have
#' not, and the error message names the failing command. Nothing is rolled
#' back -- in particular a declaration before the failure remains.
#'
#' Every error inherits from class `zusmt_error`, after a more specific one:
#'
#' * `zusmt_syntax_error`: the text does not parse. Nothing has run.
#' * `zusmt_smtlib_error`: the solver rejected a command, such as an
#'   assertion using an undeclared name.
#' * `zusmt_unsupported_input`: an assertion is outside what the solver's
#'   logic can decide -- a non-difference constraint under `QF_IDL` or
#'   `QF_RDL`. The assertion is not added.
#' * `zusmt_input_too_deep`: the input nests deeper than the solver can
#'   take: 10,000 levels of parentheses, or fewer where the C stack is small.
#'   Text past 10,000 levels is refused before anything runs. Below that, a
#'   command whose terms need more C stack than is left fails with the same
#'   class, and the commands before it have taken effect.
#'
#' @section Differences from SMT-LIB:
#' These come from the bundled solver, and are worth knowing when running a
#' script written for another one.
#'
#' * `pop` discards assertions but not declarations: a constant declared
#'   after a `push` is still declared after the matching `pop`.
#' * `(get-value ...)`, `(get-model)` and `(get-info ...)` print their answer
#'   rather than returning it; use [smt_model()] for values. Constants
#'   introduced with `define-fun` do not appear in [smt_model()].
#' * `(reset)` is not supported, nor are `(get-info :name)` and
#'   `(get-info :version)`, nor the `abs` and `to_real` functions.
#'
#' @param solver A solver from [smt_solver()].
#' @param text A single string of SMT-LIB2 input. Newlines are fine, and
#'   several commands may appear in one call.
#' @return The solver, invisibly, so calls can be chained. Anything the script
#'   prints — the output of `get-model`, `get-value`, `get-info` or `echo`, for
#'   instance — is written to the console.
#' @export
#' @examples
#' s <- smt_solver("QF_LRA")
#' smt_assert(s, "
#'   (declare-const x Real)
#'   (declare-const y Real)
#'   (assert (> x y))
#'   (assert (> y 0.0))
#' ")
#' smt_check(s)
smt_assert <- function(solver, text) {
  check_solver(solver)
  if (!is.character(text) || length(text) != 1L) {
    stop("`text` must be a single string", call. = FALSE)
  }
  printed <- .Call(C_solver_run, solver$ptr, text, stack_budget())
  if (nzchar(printed)) cat(printed)
  invisible(solver)
}

#' Check satisfiability
#'
#' @param solver A solver from [smt_solver()].
#' @param timeout Seconds to allow the search, or `Inf` for no limit. On
#'   expiry the result is `"unknown"` and a warning of class `zusmt_timeout`
#'   is signalled.
#'
#'   The bound is honoured where the solver checks whether to keep searching,
#'   which is its SAT loop, so a solve can overrun it while inside
#'   preprocessing or a single long theory propagation. Treat it as a floor on
#'   when the call returns rather than a hard guarantee.
#' @return `"sat"`, `"unsat"` or `"unknown"`.
#'
#'   A timeout reports `"unknown"`, since a solve that ran out of time has not
#'   decided anything -- the warning is what distinguishes it from a solver
#'   that gave up on its own.
#'
#'   A long search can be interrupted. Because the poll that notices a pending
#'   interrupt also consumes it, the interrupt is re-signalled from R as a
#'   condition inheriting from `interrupt`, so `tryCatch(interrupt = )` works;
#'   with no handler it becomes an error rather than returning a value.
#' @export
#' @examples
#' s <- smt_solver("QF_LIA")
#' smt_assert(s, "(declare-const x Int) (assert (> x 0)) (assert (< x 0))")
#' smt_check(s)
#'
#' # A bounded solve on a problem that is hard rather than large.
#' smt_check(s, timeout = 10)
smt_check <- function(solver, timeout = Inf) {
  check_solver(solver)
  if (!is.numeric(timeout) || length(timeout) != 1L) {
    stop("`timeout` must be a single number", call. = FALSE)
  }
  solver_check(solver$ptr, timeout)
}

#' The model of a satisfiable problem
#'
#' @param solver A solver from [smt_solver()], on which [smt_check()] has just
#'   returned `"sat"`. A model is refused, with an error of class
#'   `zusmt_stale_result`, once anything that can change the answer has been
#'   sent with [smt_assert()] since -- an assertion, `push` or `pop` -- because
#'   it would describe a problem that no longer exists. Commands that only
#'   read, such as `(get-value ...)` or `(echo ...)`, and declarations do not
#'   affect it.
#' @return A named list, one element per 0-ary declaration, each name once. Booleans come back
#'   as logicals and numbers as doubles carrying an `"exact"` attribute with
#'   the solver's exact rational, since an SMT rational need not be
#'   representable as a double. Values of other sorts come back as the solver's
#'   own printed form.
#'
#'   Functions of arity greater than zero are omitted: they have no single
#'   value to report.
#' @export
#' @examples
#' s <- smt_solver("QF_LIA")
#' smt_assert(s, "(declare-const x Int) (assert (= x 42))")
#' smt_check(s)
#' smt_model(s)
smt_model <- function(solver) {
  check_solver(solver)
  .Call(C_solver_model, solver$ptr, stack_budget())
}

#' A Craig interpolant between two groups of assertions
#'
#' Given assertions that are unsatisfiable together, split into a group `A`
#' and everything else `B`, an interpolant is a formula that follows from `A`,
#' contradicts `B`, and mentions only the symbols `A` and `B` share. It is a
#' summary of why the two conflict, in their shared vocabulary -- which is
#' what makes it useful for abstraction and for explaining a contradiction in
#' terms neither side owns alone.
#'
#' Requires a solver created with `smt_solver(interpolants = TRUE)`, since
#' whether a proof is recorded is fixed when the solver is built. Enabling it
#' can make `QF_LIA` checks much slower; see [smt_solver()].
#'
#' The bundled solver interpolates `QF_UF`, `QF_LIA` and `QF_LRA` problems,
#' and only some `QF_IDL` and `QF_RDL` ones. For the other logics, and for the
#' difference-logic problems it cannot handle, the result is an error of class
#' `zusmt_unsupported_input`.
#'
#' @param solver A solver from [smt_solver()], created with
#'   `interpolants = TRUE`, on which [smt_check()] has returned `"unsat"` and
#'   to which nothing has been asserted since (otherwise an error of class
#'   `zusmt_stale_result`).
#' @param a Names of the assertions forming group `A`, as given with
#'   `(! ... :named n)`. Every other assertion forms `B`.
#' @return A character vector of interpolants as SMT-LIB terms, usually of
#'   length one. Negative and fractional numbers are written the SMT-LIB way,
#'   `(- 1)` and `(/ 16 5)`, so the result can be given to another solver.
#' @seealso [smt_solver()], [smt_unsat_core()]
#' @export
#' @examples
#' s <- smt_solver("QF_LIA", interpolants = TRUE)
#' smt_assert(s, "
#'   (declare-const x Int)
#'   (declare-const y Int)
#'   (assert (! (and (> x 5) (= y x)) :named A))
#'   (assert (! (< y 3) :named B))
#' ")
#' smt_check(s)
#' smt_interpolant(s, "A")
smt_interpolant <- function(solver, a) {
  check_solver(solver)
  if (!is.character(a) || length(a) == 0L || anyNA(a)) {
    stop("`a` must be a character vector of assertion names", call. = FALSE)
  }
  .Call(C_solver_interpolant, solver$ptr, a, stack_budget())
}

#' Release a solver
#'
#' Frees the solver's memory without waiting for garbage collection. Using the
#' solver afterwards is an error rather than a crash.
#'
#' @param solver A solver from [smt_solver()].
#' @return `NULL`, invisibly.
#' @export
#' @examples
#' s <- smt_solver()
#' smt_release(s)
smt_release <- function(solver) {
  check_solver(solver)
  solver_release(solver$ptr)
  invisible(NULL)
}

#' Print a solver
#'
#' @param x A solver from [smt_solver()].
#' @param ... Ignored, for compatibility with [print()].
#' @return `x`, invisibly. Called for the side effect of printing the solver's
#'   logic and whether it has been released.
#' @export
#' @examples
#' print(smt_solver("QF_LIA"))
print.zusmt_solver <- function(x, ...) {
  # A pointer check, not a solve. This used to call solver_check() to find out
  # whether the handle was still usable, which ran a full satisfiability check
  # to answer it -- more than a second on a modest problem, and unbounded on a
  # hard one, just to print one line.
  live <- solver_is_live(x$ptr)

  cat("<zusmt solver: ", x$logic, if (!live) " (released)" else "", ">\n", sep = "")
  invisible(x)
}

check_solver <- function(solver) {
  if (!inherits(solver, "zusmt_solver")) {
    stop("`solver` must come from smt_solver()", call. = FALSE)
  }
  invisible(TRUE)
}

# Called from C++ (zusmt::raise_condition in src/boundary.h) to signal an
# error with a class of its own. Through R rather than built in C so the
# condition's call is the smt_*() function the user called: .Call() is a
# builtin and has no frame, so the frame before this one is that function's.
raise_condition <- function(class, message, output = "") {
  # Anything the earlier commands of a failing script printed, which would
  # otherwise be lost with the error.
  if (nzchar(output)) cat(output)
  stop(errorCondition(
    message,
    class = c(class, "zusmt_error"),
    call = sys.call(-1L)
  ))
}
