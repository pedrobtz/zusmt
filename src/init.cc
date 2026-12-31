#define R_NO_REMAP
#include <R.h>
#include <Rinternals.h>
#include <R_ext/Rdynload.h>
#include <R_ext/Visibility.h>

// The SAT half's routines (src/zusat.c, from zusat). zusat.h declares them
// with C linkage, so it is included inside extern "C" here.
extern "C" {
#include "zusat.h"
}

extern "C" SEXP C_toolchain_report(void);
extern "C" SEXP C_solver_new(SEXP logic_name, SEXP unsat_cores, SEXP interpolants, SEXP budget);
extern "C" SEXP C_solver_assert_var(SEXP xp, SEXP name, SEXP negated, SEXP budget);
extern "C" SEXP C_solver_check(SEXP xp, SEXP timeout, SEXP budget);
extern "C" SEXP C_supported_logics(void);
extern "C" SEXP C_solver_run(SEXP xp, SEXP text, SEXP budget);
extern "C" SEXP C_solver_model(SEXP xp, SEXP budget);
extern "C" SEXP C_solver_unsat_core(SEXP xp, SEXP named_only, SEXP budget);
extern "C" SEXP C_solver_interpolant(SEXP xp, SEXP names, SEXP budget);
extern "C" SEXP C_solver_is_live(SEXP xp);
extern "C" SEXP C_solver_release(SEXP xp);
extern "C" SEXP C_solver_assert_pigeonhole(SEXP xp, SEXP holes, SEXP budget);
extern "C" SEXP C_arm_test_interrupt(SEXP polls);
extern "C" SEXP C_probe_poll_twice(void);
extern "C" SEXP C_probe_poll_then_check(void);
extern "C" SEXP C_throw_from_cpp(void);
extern "C" SEXP C_max_nesting(void);
extern "C" SEXP C_os_stack_remaining(void);
extern "C" SEXP C_stack_usable(SEXP budget, SEXP os_figure);
extern "C" SEXP C_address_sanitized(void);

static R_CallMethodDef const CallEntries[] = {
    {"C_toolchain_report", (DL_FUNC) &C_toolchain_report, 0},
    {"C_solver_new", (DL_FUNC) &C_solver_new, 4},
    {"C_solver_assert_var", (DL_FUNC) &C_solver_assert_var, 4},
    {"C_solver_check", (DL_FUNC) &C_solver_check, 3},
    {"C_supported_logics", (DL_FUNC) &C_supported_logics, 0},
    {"C_solver_run", (DL_FUNC) &C_solver_run, 3},
    {"C_solver_model", (DL_FUNC) &C_solver_model, 2},
    {"C_solver_unsat_core", (DL_FUNC) &C_solver_unsat_core, 3},
    {"C_solver_interpolant", (DL_FUNC) &C_solver_interpolant, 3},
    {"C_solver_is_live", (DL_FUNC) &C_solver_is_live, 1},
    {"C_solver_release", (DL_FUNC) &C_solver_release, 1},
    {"C_solver_assert_pigeonhole", (DL_FUNC) &C_solver_assert_pigeonhole, 3},
    {"C_arm_test_interrupt", (DL_FUNC) &C_arm_test_interrupt, 1},
    {"C_probe_poll_twice", (DL_FUNC) &C_probe_poll_twice, 0},
    {"C_probe_poll_then_check", (DL_FUNC) &C_probe_poll_then_check, 0},
    {"C_throw_from_cpp", (DL_FUNC) &C_throw_from_cpp, 0},
    {"C_max_nesting", (DL_FUNC) &C_max_nesting, 0},
    {"C_os_stack_remaining", (DL_FUNC) &C_os_stack_remaining, 0},
    {"C_stack_usable", (DL_FUNC) &C_stack_usable, 2},
    {"C_address_sanitized", (DL_FUNC) &C_address_sanitized, 0},
    // SAT (CaDiCaL)
    {"zusat_solver_new", (DL_FUNC) &zusat_solver_new, 1},
    {"zusat_add_clauses", (DL_FUNC) &zusat_add_clauses, 3},
    {"zusat_solve", (DL_FUNC) &zusat_solve, 4},
    {"zusat_value", (DL_FUNC) &zusat_value, 2},
    {"zusat_failed", (DL_FUNC) &zusat_failed, 2},
    {"zusat_set_option", (DL_FUNC) &zusat_set_option, 3},
    {"zusat_get_option", (DL_FUNC) &zusat_get_option, 2},
    {"zusat_n_vars", (DL_FUNC) &zusat_n_vars, 1},
    {"zusat_n_clauses", (DL_FUNC) &zusat_n_clauses, 1},
    {"zusat_limit", (DL_FUNC) &zusat_limit, 3},
    {"zusat_constrain", (DL_FUNC) &zusat_constrain, 2},
    {"zusat_constraint_failed",(DL_FUNC) &zusat_constraint_failed,1},
    {"zusat_fixed", (DL_FUNC) &zusat_fixed, 2},
    {"zusat_simplify", (DL_FUNC) &zusat_simplify, 1},
    {"zusat_trace_proof", (DL_FUNC) &zusat_trace_proof, 3},
    {"zusat_close_proof", (DL_FUNC) &zusat_close_proof, 1},
    {"zusat_tracing_proof", (DL_FUNC) &zusat_tracing_proof, 1},
    {"zusat_conclude", (DL_FUNC) &zusat_conclude, 1},
    {"zusat_max_var_get", (DL_FUNC) &zusat_max_var_get, 0},
    {"zusat_configuring", (DL_FUNC) &zusat_configuring, 1},
    {"zusat_signature", (DL_FUNC) &zusat_signature, 0},
    {"zusat_state", (DL_FUNC) &zusat_state, 1},
    {"zusat_option_bounds", (DL_FUNC) &zusat_option_bounds, 1},
    {"zusat_constraint_pending", (DL_FUNC) &zusat_constraint_pending, 1},
    {"zusat_reserve", (DL_FUNC) &zusat_reserve, 2},
    {"zusat_limits_pending", (DL_FUNC) &zusat_limits_pending, 1},
    {"zusat_limits_take", (DL_FUNC) &zusat_limits_take, 1},
    {"zusat_usable", (DL_FUNC) &zusat_usable, 1},
    {"zusat_arm_test_interrupt", (DL_FUNC) &zusat_arm_test_interrupt, 1},
    {NULL, NULL, 0}
};

extern "C" attribute_visible void R_init_zusmt(DllInfo * dll) {
    R_registerRoutines(dll, NULL, CallEntries, NULL, NULL);
    R_useDynamicSymbols(dll, FALSE);
    R_forceSymbols(dll, TRUE);
}
