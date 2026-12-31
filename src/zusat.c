#include "zusat.h"
#include "vendor/cadical/ccadical.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#if !defined(_WIN32)
#include <fcntl.h>
#include <unistd.h>
#endif

/* ------------------------------------------------------------------ */
/* Solver handle                                                       */
/*                                                                     */
/* The handle carries three things beyond the solver itself.           */
/*                                                                     */
/* The proof file, because CaDiCaL does not take ownership of it:      */
/* Solver::trace_proof wraps the FILE* in a File constructed with      */
/* close_file = 0, so closing is ours. Keeping the two together lets   */
/* the finalizer close an abandoned proof rather than leaking the      */
/* descriptor and leaving a truncated file behind.                     */
/*                                                                     */
/* The interrupt flag, because its address is handed to CaDiCaL as a   */
/* terminator callback state. A stack slot would dangle the moment a   */
/* solve exits by longjmp -- ccadical_solve can, since a contract      */
/* violation now raises an R error -- leaving CaDiCaL holding a dead   */
/* address that later inprocessing writes through. Here it lives as    */
/* long as the handle does.                                            */
/*                                                                     */
/* And enough state to answer "is this call legal right now?" before   */
/* reaching CaDiCaL, whose own REQUIRE macros report through           */
/* __PRETTY_FUNCTION__ and internal file names. That state has to be   */
/* invalidated by every call that moves CaDiCaL out of SATISFIED or    */
/* UNSATISFIED -- adding a clause, assuming, constraining, declaring   */
/* variables -- not only refreshed by the calls that move it in, or    */
/* the guard passes on a stale answer and CaDiCaL's REQUIRE fires.     */

typedef struct {
  CCaDiCaL *solver;
  FILE *proof;       /* non-NULL: we own this handle and must fclose it */
  int proof_traced;  /* 1: CaDiCaL is tracing to it, close its side first */
  long proof_pid;    /* the process that opened `proof`; see proof_foreign() */
  int interrupted;   /* address handed to ccadical_set_terminate */
  int configuring;   /* 1 until the first clause, constraint or solve */
  int last_status;   /* 0 none/invalidated, 10 satisfied, 20 unsatisfied */
  int concludable;   /* 1: a solve or simplify finished, nothing since */
  int constraint_pending; /* 1: a constraint awaits the next solve */
  unsigned limits_set;    /* bit i: limit_names[i] awaits the next solve */
  int limit_value[6];     /* its value, as given to ccadical_limit */
  int busy;          /* 1 while inside CaDiCaL; left set if it raised (#99) */
  /* LRAT only (#97): CaDiCaL writes to `raw`, and closing the proof rewrites
     it into `proof` numbered as the CNF, from the ids `ids` recorded. */
  FILE *raw;
  char *raw_path;    /* malloc'd; removed once rewritten */
  void *ids;         /* zusat_proof.cpp's recorder, connected to the solver */
  int raw_binary;    /* 1: CaDiCaL writes binary LRAT */
} zusat_handle;

/* The limits sat_limit() accepts, in the order of limits_set's bits. */
static const char *const limit_names[6] = {
  "conflicts", "decisions", "preprocessing", "localsearch", "ticks", "terminate"
};

/* Every handle carries this tag. Without checking it, any external pointer
   -- a registered routine's address, another package's handle -- was read
   as a zusat_handle and dereferenced, which crashes R. */
static SEXP handle_tag(void) {
  static SEXP tag = NULL;
  if (tag == NULL)
    tag = Rf_install("zusmt_sat_solver");
  return tag;
}

/* Called before any CaDiCaL call that can change its state, so the cached
   answers above never outlive the state they describe. */
static void invalidate(zusat_handle *h) {
  h->configuring = 0;
  h->last_status = 0;
  h->concludable = 0;
}

/* Raises an R error of class c(cls, "zusmt_error"), through the R helper
   the SMT half uses, so the condition's call is the function the user
   called. Longjmps. */
NORET static void sat_condition(const char *cls, const char *fmt, ...) {
  char msg[1024];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(msg, sizeof msg, fmt, ap);
  va_end(ap);
  SEXP ns = PROTECT(R_FindNamespace(Rf_mkString("zusmt")));
  SEXP fun = PROTECT(Rf_findFun(Rf_install("raise_condition"), ns));
  SEXP cls_s = PROTECT(Rf_mkString(cls));
  SEXP msg_s = PROTECT(Rf_mkString(msg));
  SEXP call = PROTECT(Rf_lang3(fun, cls_s, msg_s));
  Rf_eval(call, ns);
  UNPROTECT(5);
  Rf_error("%s", msg); /* unreachable: raise_condition() always signals */
}

/* ------------------------------------------------------------------ */
/* A call CaDiCaL refused                                              */
/*                                                                     */
/* CaDiCaL checks its contracts as it goes: ccadical_add checks each   */
/* literal as it arrives, so when it refuses one, the literals before  */
/* it are already in its open clause, and the next clause added would  */
/* continue that one (#99). A refusal reaches R as an Rf_error raised  */
/* from inside CaDiCaL (ZUSAT_FATAL), which longjmps out of the call   */
/* and so out of anything that could undo it. So every call that       */
/* changes CaDiCaL's state runs between enter() and leave(), and a     */
/* handle left busy was abandoned part-way: every later use of it is   */
/* refused with class zusmt_sat_unusable. Only the finalizer still     */
/* touches it, to close the proof and release the solver.              */
/*                                                                     */
/* The package's own checks come first, so its own errors are raised   */
/* before enter() or after leave(), never between them.                 */

static void enter(zusat_handle *h) { h->busy = 1; }
static void leave(zusat_handle *h) { h->busy = 0; }

static zusat_handle *handle_from(SEXP xptr) {
  if (TYPEOF(xptr) != EXTPTRSXP)
    Rf_error("invalid solver handle");
  if (R_ExternalPtrTag(xptr) != handle_tag())
    Rf_error("not a zusmt SAT solver handle");
  zusat_handle *h = (zusat_handle *) R_ExternalPtrAddr(xptr);
  if (h == NULL)
    Rf_error("solver handle is no longer valid");
  if (h->busy)
    sat_condition("zusmt_sat_unusable",
                  "this solver is unusable: CaDiCaL refused an earlier call "
                  "part-way through, which can leave part of a clause inside "
                  "it. Create a new solver");
  return h;
}

/* Whether handle_from() would accept the handle, for print(). */
SEXP zusat_usable(SEXP xptr) {
  if (TYPEOF(xptr) != EXTPTRSXP || R_ExternalPtrTag(xptr) != handle_tag())
    Rf_error("not a zusmt SAT solver handle");
  zusat_handle *h = (zusat_handle *) R_ExternalPtrAddr(xptr);
  return Rf_ScalarLogical(h != NULL && !h->busy);
}

static CCaDiCaL *solver_from(SEXP xptr) {
  return handle_from(xptr)->solver;
}

/* ------------------------------------------------------------------ */
/* Fork                                                                */
/*                                                                     */
/* The proof FILE* is the one thing a handle owns that a forked child  */
/* shares with its parent: the descriptor, and a copy of the parent's  */
/* unflushed buffer. Whatever the child writes or flushes lands in the */
/* parent's proof, so a child that collected the solver used to write  */
/* the buffered steps a second time and leave a proof no checker       */
/* accepts (#60). So the proof belongs to the process that opened it,  */
/* as siblings' handles belong to theirs: in any other process, calls  */
/* that could write a step or close the file are refused, and the      */
/* finalizer abandons the stream rather than flushing it. Windows has  */
/* no fork(), and every process there is the owner.                    */

static long current_pid(void) {
#if defined(_WIN32)
  return 0;
#else
  return (long) getpid();
#endif
}

static int proof_foreign(const zusat_handle *h) {
  return h->proof != NULL && h->proof_pid != current_pid();
}

/* For every call that can make CaDiCaL write a proof step (adding,
   constraining, declaring variables, solving, simplifying, concluding) or
   close the proof. */
static void check_proof_owner(const zusat_handle *h) {
  if (proof_foreign(h))
    Rf_error("this solver is tracing a proof for process %ld, and this is a "
             "forked process (%ld): writing to the proof or closing it here "
             "would corrupt the parent's. Use the solver in the process that "
             "started the proof, or create a new one here",
             h->proof_pid, current_pid());
}

/* Gives up a foreign process's copy of the proof stream without writing
   it. The descriptor is pointed at /dev/null first, so the buffer the fork
   copied goes nowhere even if this process later flushes every stream
   (exit() does); then the FILE is closed. Without /dev/null it is left
   open, unflushed: a leak in a child, not a corrupt proof. */
static void abandon_stream(FILE *f) {
#if !defined(_WIN32)
  int sink = open("/dev/null", O_WRONLY);
  if (sink >= 0) {
    int redirected = dup2(sink, fileno(f)) >= 0;
    close(sink);
    if (redirected)
      fclose(f);
  }
#else
  (void) f;
#endif
}

/* Defined in zusat_proof.cpp. */
void *zusat_ids_connect(CCaDiCaL *solver);
void zusat_ids_disconnect(CCaDiCaL *solver, void *ids);
int zusat_lrat_renumber(void *ids, FILE *raw, FILE *out, int binary);

static void forget_raw(zusat_handle *h) {
  if (h->ids != NULL)
    zusat_ids_disconnect(h->solver, h->ids);
  h->ids = NULL;
  free(h->raw_path);
  h->raw_path = NULL;
  h->raw = NULL;
}

/* In a foreign process: CaDiCaL's side, then both streams, unwritten. The
   scratch file is the parent's, so it stays.

   CaDiCaL's side must be closed first. Its tracer writes to the FILE until
   then, and releasing the solver does write: ~Internal traces the deletion
   of garbage binary clauses it deferred, skipped only once CaDiCaL's own
   File is closed. Closing that File writes nothing (CaDiCaL does not own
   the FILE, so it only lets go of it). Closing the FILE first had the
   release write to a stream already fclose()d, which glibc has freed
   (#98). */
static void abandon_proof(zusat_handle *h) {
  if (h->proof_traced)
    ccadical_close_proof(h->solver);
  h->proof_traced = 0;
  if (h->raw != NULL)
    abandon_stream(h->raw);
  forget_raw(h);
  abandon_stream(h->proof);
  h->proof = NULL;
}

/* In the owning process: CaDiCaL's side first, so nothing it does later --
   releasing the solver included -- writes to a stream; then the LRAT
   rewrite, if there is one; then the files. Returns 0 if the rewrite or
   closing the file failed. Calls nothing of R's, so the finalizer can use
   it. */
static int finish_proof(zusat_handle *h) {
  if (h->proof_traced)
    ccadical_close_proof(h->solver);
  h->proof_traced = 0;
  int ok = 1;
  if (h->raw != NULL) {
    /* No recorder only when tracing failed to start: nothing to rewrite. */
    ok = h->ids != NULL &&
         zusat_lrat_renumber(h->ids, h->raw, h->proof, h->raw_binary);
    fclose(h->raw);
    remove(h->raw_path);
  }
  forget_raw(h);
  if (fclose(h->proof) != 0)
    ok = 0;
  h->proof = NULL;
  return ok;
}

static void zusat_finalize(SEXP xptr) {
  zusat_handle *h = (zusat_handle *) R_ExternalPtrAddr(xptr);
  if (h != NULL) {
    /* In a fork, no fclose: it would write the parent's buffered steps to
       the parent's file. Either way CaDiCaL's side is closed first, and
       only if it actually started tracing: close_proof_trace requires a
       live tracer and would raise from inside a finalizer otherwise. */
    if (proof_foreign(h))
      abandon_proof(h);
    else if (h->proof != NULL)
      finish_proof(h);
    ccadical_release(h->solver);
    free(h);
    R_ClearExternalPtr(xptr);
  }
}

SEXP zusat_solver_new(SEXP state) {
  zusat_handle *h = (zusat_handle *) calloc(1, sizeof(zusat_handle));
  if (h == NULL)
    Rf_error("could not allocate solver handle");
  h->solver = ccadical_init();
  if (h->solver == NULL) {
    free(h);
    Rf_error("could not allocate CaDiCaL solver");
  }
  h->configuring = 1;
  /* `state` is an environment the R layer keeps per solver (auxiliary
     variable ranges); the pointer's protected slot keeps it alive. */
  SEXP xptr = PROTECT(R_MakeExternalPtr(h, handle_tag(), state));
  R_RegisterCFinalizerEx(xptr, zusat_finalize, TRUE);
  Rf_setAttrib(xptr, R_ClassSymbol, Rf_mkString("zusmt_sat_solver"));
  UNPROTECT(1);
  return xptr;
}

/* ------------------------------------------------------------------ */
/* Literal validation                                                  */
/*                                                                     */
/* CaDiCaL allocates its variable arrays densely up to the largest     */
/* index it has seen, and its own input check rejects only INT_MIN.    */
/* So a single stray large literal -- a row id, a hash, INT_MAX -- has */
/* CaDiCaL request billions of slots and the process dies to the OOM   */
/* killer with no R error to catch. The ceiling is enforced in R,      */
/* where the message can name the argument; this is the last line of   */
/* defence for anything reaching C by another route.                   */

SEXP zusat_max_var_get(void) {
  return Rf_ScalarInteger(ZUSAT_MAX_VAR);
}

static void check_lits(const int *lits, R_xlen_t n) {
  for (R_xlen_t i = 0; i < n; i++) {
    if (lits[i] == NA_INTEGER)
      Rf_error("literals must not be NA");
    if (lits[i] == 0)
      Rf_error("0 is not a valid literal (clauses are terminated automatically)");
    if (lits[i] > ZUSAT_MAX_VAR || lits[i] < -ZUSAT_MAX_VAR)
      Rf_error("literal %d exceeds the maximum variable index %d",
               lits[i], ZUSAT_MAX_VAR);
  }
}

/* ------------------------------------------------------------------ */
/* Proof tracing                                                       */

SEXP zusat_trace_proof(SEXP xptr, SEXP path, SEXP raw_path) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(path) != STRSXP || XLENGTH(path) != 1)
    Rf_error("proof path must be a single string");
  if (TYPEOF(raw_path) != STRSXP || XLENGTH(raw_path) != 1)
    Rf_error("scratch path must be a single string");
  if (h->proof != NULL)
    Rf_error("this solver is already tracing a proof");
  /* CaDiCaL requires state CONFIGURING: a proof begun later records only
     part of the derivation, which is worse than none because it still looks
     checkable. Checked here so the caller gets this message rather than a
     contract violation reported against an internal function name. */
  if (!h->configuring)
    Rf_error("start tracing before adding clauses or solving: CaDiCaL can "
             "only trace a complete proof from a freshly created solver");

  /* A VeriPB proof names the formula's constraints by position too, and
     its header line is written only by CaDiCaL's DIMACS parser, so through
     the API it comes out with neither (#97). */
  if (ccadical_get_option(h->solver, "veripb"))
    sat_condition("zusmt_sat_unsupported_proof",
                  "a VeriPB proof cannot be traced through the API: CaDiCaL "
                  "writes its header only when it reads the formula itself. "
                  "Use \"drat\" or \"lrat\"");
  /* CaDiCaL picks FRAT over LRAT, and FRAT names every original clause as
     it is added, so only LRAT is renumbered. */
  int renumber = ccadical_get_option(h->solver, "lrat") &&
                 !ccadical_get_option(h->solver, "frat");

  const char *file = CHAR(STRING_ELT(path, 0));
  /* "wb", not "w". On Windows text mode rewrites every \n as \r\n, and the
     binary proof encoding emits raw bytes -- a variable-byte literal can be
     0x0A -- so text mode silently corrupts the proof. CaDiCaL opens its own
     proof files with "wb" for the same reason (File::write_file). Binary mode
     is equally correct for the textual formats: they are written with \n
     line endings, which every checker accepts. */
  FILE *f = fopen(file, "wb");
  if (f == NULL)
    Rf_error("could not open '%s' for writing", file);
  FILE *raw = NULL;
  char *raw_copy = NULL;
  if (renumber) {
    const char *scratch = CHAR(STRING_ELT(raw_path, 0));
    raw = fopen(scratch, "w+b");
    raw_copy = (char *) malloc(strlen(scratch) + 1);
    if (raw == NULL || raw_copy == NULL) {
      if (raw != NULL) {
        fclose(raw);
        remove(scratch);
      }
      free(raw_copy);
      fclose(f);
      Rf_error("could not open a scratch file for the LRAT proof");
    }
    strcpy(raw_copy, scratch);
  }

  /* Record the handle before handing it over, so ownership is unambiguous
     however this call exits: if ccadical_trace_proof raises, the finalizer
     still closes the file instead of leaking the descriptor. */
  h->proof = f;
  h->raw = raw;
  h->raw_path = raw_copy;
  h->raw_binary = ccadical_get_option(h->solver, "binary") != 0;
  h->proof_traced = 0;
  h->proof_pid = current_pid();
  enter(h);
  int traced = ccadical_trace_proof(h->solver, renumber ? raw : f, file);
  if (traced)
    h->proof_traced = 1;
  if (traced && renumber)
    h->ids = zusat_ids_connect(h->solver);
  leave(h);
  if (!traced || (renumber && h->ids == NULL)) {
    finish_proof(h);
    if (!traced)
      Rf_error("could not start proof tracing to '%s'", file);
    Rf_error("could not allocate the LRAT renumbering for '%s'", file);
  }
  return R_NilValue;
}

SEXP zusat_close_proof(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);
  if (h->proof == NULL)
    Rf_error("this solver is not tracing a proof");
  check_proof_owner(h);
  enter(h);
  int ok = finish_proof(h);
  leave(h);
  if (!ok)
    Rf_error("could not finish writing the proof");
  return R_NilValue;
}

SEXP zusat_tracing_proof(SEXP xptr) {
  return Rf_ScalarLogical(handle_from(xptr)->proof != NULL);
}

SEXP zusat_conclude(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);
  /* conclude() requires SATISFIED, UNSATISFIED or INCONCLUSIVE: a solve that
     finished, including one that returned "unknown", with nothing since. */
  if (!h->concludable)
    Rf_error("no solve to conclude: call sat_solve() first, and conclude "
             "before adding clauses or constraints");
  check_proof_owner(h);
  enter(h);
  ccadical_conclude(h->solver);
  leave(h);
  return R_NilValue;
}

SEXP zusat_state(SEXP xptr) {
  handle_from(xptr);
  return R_ExternalPtrProtected(xptr);
}

/* ------------------------------------------------------------------ */
/* Interrupt handling                                                  */
/*                                                                     */
/* R_CheckUserInterrupt longjmps, which would tear through CaDiCaL's   */
/* C++ frames without running destructors and leak the solver's arena. */
/* Instead we run the check under R_ToplevelExec, which catches the    */
/* jump, and report it back through a flag. CaDiCaL then unwinds       */
/* normally and we raise the R error from safe ground.                 */

static void check_interrupt_body(void *ignored) {
  (void) ignored;
  R_CheckUserInterrupt();
}

/* The interrupt sites, and a test hook over them (#80). An interrupt can
   land at three kinds of place in the SAT half: between R evaluations, at
   the entry of a batch add or a solve (interrupt_site(), before the call
   changes anything), and at each poll of CaDiCaL's terminator. The last two
   count down a countdown that tests arm with zusat_arm_test_interrupt(n):
   the site where it reaches zero behaves as a user interrupt there would,
   so a test can land an interrupt at every site in turn rather than sweep
   a wall-clock limit and hope. Nothing arms it outside the tests. */
static int test_interrupt_countdown = -1;
static int test_interrupt_sites = 0;

static int test_interrupt_fires(void) {
  test_interrupt_sites++;
  if (test_interrupt_countdown < 0)
    return 0;
  if (test_interrupt_countdown == 0) {
    test_interrupt_countdown = -1;
    return 1;
  }
  test_interrupt_countdown--;
  return 0;
}

/* Arms the hook to fire at the n-th site from now, counted from 0, or
   disarms it for n < 0. Returns the number of sites passed since the last
   call, so a test can count the sites an operation has. */
SEXP zusat_arm_test_interrupt(SEXP n) {
  if (TYPEOF(n) != INTSXP || XLENGTH(n) != 1 || INTEGER(n)[0] == NA_INTEGER)
    Rf_error("n must be a single integer");
  int passed = test_interrupt_sites;
  test_interrupt_sites = 0;
  test_interrupt_countdown = INTEGER(n)[0] < 0 ? -1 : INTEGER(n)[0];
  return Rf_ScalarInteger(passed);
}

/* At the entry of a call that changes the solver, after its checks and
   before its first change: an interrupt already pending lands here, so it
   stops the call before anything is added, rather than after it all is. No
   resource is held, so R_CheckUserInterrupt() may longjmp. When the test
   hook fires here it signals R's interrupt condition the same way, through
   signal_test_interrupt() in R/sat-solver.R. */
static void interrupt_site(void) {
  if (test_interrupt_fires()) {
    SEXP name = PROTECT(Rf_mkString("zusmt"));
    SEXP ns = PROTECT(R_FindNamespace(name));
    SEXP fun = PROTECT(Rf_findFun(Rf_install("signal_test_interrupt"), ns));
    SEXP call = PROTECT(Rf_lang1(fun));
    Rf_eval(call, ns);
    UNPROTECT(4);
  }
  R_CheckUserInterrupt();
}

static int terminate_cb(void *state) {
  int *interrupted = (int *) state;
  if (test_interrupt_fires() ||
      R_ToplevelExec(check_interrupt_body, NULL) == FALSE) {
    *interrupted = 1;
    return 1; /* ask CaDiCaL to stop at its next safe point */
  }
  return 0;
}

/* ------------------------------------------------------------------ */
/* Clause input                                                        */

/* A whole batch in one call, so an interrupt or a setTimeLimit() error,
   which R raises only between evaluations, lands before the first clause or
   after the last (#103). Everything that can fail is checked first. `aux`,
   if not NULL, is the solver's auxiliary ranges with the batch's own added,
   bound once the clauses are in: sat_solver() creates the binding, so
   rebinding it allocates nothing and cannot fail. */
SEXP zusat_add_clauses(SEXP xptr, SEXP clauses, SEXP aux) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(clauses) != VECSXP)
    Rf_error("clauses must be a list");
  R_xlen_t m = XLENGTH(clauses);
  for (R_xlen_t j = 0; j < m; j++) {
    SEXP lits = VECTOR_ELT(clauses, j);
    if (TYPEOF(lits) != INTSXP)
      Rf_error("clause must be an integer vector");
    check_lits(INTEGER(lits), XLENGTH(lits));
  }
  SEXP state = R_ExternalPtrProtected(xptr);
  SEXP sym = Rf_install("aux");
  if (aux != R_NilValue &&
      (TYPEOF(aux) != INTSXP || TYPEOF(state) != ENVSXP ||
       R_existsVarInFrame(state, sym) == FALSE))
    Rf_error("auxiliary ranges must be an integer matrix for a solver's state");
  check_proof_owner(h);
  interrupt_site();

  invalidate(h);
  enter(h);
  for (R_xlen_t j = 0; j < m; j++) {
    SEXP lits = VECTOR_ELT(clauses, j);
    R_xlen_t n = XLENGTH(lits);
    const int *p = INTEGER(lits);
    for (R_xlen_t i = 0; i < n; i++)
      ccadical_add(h->solver, p[i]);
    ccadical_add(h->solver, 0); /* terminate clause */
  }
  leave(h);
  if (aux != R_NilValue)
    Rf_defineVar(sym, aux, state);

  return R_NilValue;
}

/* ------------------------------------------------------------------ */
/* Solving                                                             */

/* `constraint` (NULL or a clause) and `limits` (NULL or a named integer
   vector of sat_limit() values) are applied to this solve only, in the same
   call, so an interrupt cannot land between setting them and the solve that
   consumes them and leave them pending for the caller's next solve (#104).
   sat_solutions() passes them; sat_solve() passes NULL. */
SEXP zusat_solve(SEXP xptr, SEXP assumptions, SEXP constraint, SEXP limits) {
  zusat_handle *h = handle_from(xptr);

  if (TYPEOF(assumptions) != INTSXP)
    Rf_error("assumptions must be an integer vector");
  R_xlen_t na = XLENGTH(assumptions);
  const int *ap = INTEGER(assumptions);
  check_lits(ap, na);
  if (constraint != R_NilValue) {
    if (TYPEOF(constraint) != INTSXP)
      Rf_error("constraint must be an integer vector");
    check_lits(INTEGER(constraint), XLENGTH(constraint));
  }
  R_xlen_t nl = 0;
  if (limits != R_NilValue) {
    if (TYPEOF(limits) != INTSXP)
      Rf_error("limits must be a named integer vector");
    nl = XLENGTH(limits);
    SEXP names = Rf_getAttrib(limits, R_NamesSymbol);
    if (nl > 0 && TYPEOF(names) != STRSXP)
      Rf_error("limits must be a named integer vector");
    for (R_xlen_t i = 0; i < nl; i++) {
      int known = 0;
      for (int j = 0; j < 6; j++)
        known |= strcmp(CHAR(STRING_ELT(names, i)), limit_names[j]) == 0;
      if (!known || INTEGER(limits)[i] == NA_INTEGER)
        Rf_error("limits must be a named integer vector");
    }
  }
  check_proof_owner(h);
  interrupt_site();

  invalidate(h);
  enter(h);
  if (nl > 0) {
    SEXP names = Rf_getAttrib(limits, R_NamesSymbol);
    for (R_xlen_t i = 0; i < nl; i++)
      ccadical_limit(h->solver, CHAR(STRING_ELT(names, i)),
                     INTEGER(limits)[i]);
  }
  if (constraint != R_NilValue) {
    R_xlen_t nc = XLENGTH(constraint);
    const int *cp = INTEGER(constraint);
    for (R_xlen_t i = 0; i < nc; i++)
      ccadical_constrain(h->solver, cp[i]);
    ccadical_constrain(h->solver, 0);
  }
  for (R_xlen_t i = 0; i < na; i++)
    ccadical_assume(h->solver, ap[i]);

  h->interrupted = 0;
  ccadical_set_terminate(h->solver, &h->interrupted, terminate_cb);
  int res = ccadical_solve(h->solver);
  ccadical_set_terminate(h->solver, NULL, NULL);
  leave(h);
  /* The solve consumed the constraint and the limits, whatever it returned
     (CaDiCaL's External::reset_limits). */
  h->constraint_pending = 0;
  h->limits_set = 0;

  if (h->interrupted) {
    /* CaDiCaL has unwound cleanly; now it is safe to longjmp. */
    sat_condition("zusmt_sat_interrupted", "solve interrupted");
  }

  h->last_status = res;
  h->concludable = 1;

  const char *status;
  switch (res) {
    case 10: status = "sat";     break;
    case 20: status = "unsat";   break;
    default: status = "unknown"; break;
  }
  return Rf_mkString(status);
}

/* ------------------------------------------------------------------ */
/* Results                                                             */

SEXP zusat_value(SEXP xptr, SEXP vars) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(vars) != INTSXP)
    Rf_error("vars must be an integer vector");
  /* val() requires state SATISFIED. Without this the caller gets CaDiCaL's
     contract violation, which names an internal function and aborts. */
  if (h->last_status != 10)
    Rf_error("no model available: call sat_solve() first and check that it "
             "returned \"sat\"");

  R_xlen_t n = XLENGTH(vars);
  const int *vp = INTEGER(vars);
  check_lits(vp, n);

  SEXP out = PROTECT(Rf_allocVector(LGLSXP, n));
  int *op = LOGICAL(out);

  /* Beyond max_var the solver holds no information, and asking anyway used
     to yield a confident FALSE. Report it the same way as an unassigned
     variable: there is no value here. */
  int known = ccadical_vars(h->solver);
  for (R_xlen_t i = 0; i < n; i++) {
    if (vp[i] > known) {
      op[i] = NA_LOGICAL;
    } else {
      int v = ccadical_val(h->solver, vp[i]);
      op[i] = (v == 0) ? NA_LOGICAL : (v > 0);
    }
  }
  UNPROTECT(1);
  return out;
}

SEXP zusat_failed(SEXP xptr, SEXP assumptions) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(assumptions) != INTSXP)
    Rf_error("assumptions must be an integer vector");
  /* failed() requires state UNSATISFIED. */
  if (h->last_status != 20)
    Rf_error("no failed assumptions available: sat_failed() needs a solve "
             "that returned \"unsat\"");

  R_xlen_t n = XLENGTH(assumptions);
  const int *ap = INTEGER(assumptions);
  check_lits(ap, n);

  SEXP out = PROTECT(Rf_allocVector(LGLSXP, n));
  int *op = LOGICAL(out);

  for (R_xlen_t i = 0; i < n; i++)
    op[i] = (ccadical_failed(h->solver, ap[i]) != 0);

  UNPROTECT(1);
  return out;
}

/* ------------------------------------------------------------------ */
/* Options and introspection                                           */

SEXP zusat_configuring(SEXP xptr) {
  return Rf_ScalarLogical(handle_from(xptr)->configuring != 0);
}

/* Defined in zusat_options.cpp: CaDiCaL's option table is C++ only. */
int zusat_option_range(const char *name, int *lo, int *hi);

static const char *option_name(SEXP name) {
  if (TYPEOF(name) != STRSXP || XLENGTH(name) != 1 ||
      STRING_ELT(name, 0) == NA_STRING)
    Rf_error("option name must be a single string");
  const char *nm = CHAR(STRING_ELT(name, 0));
  int lo, hi;
  if (!zusat_option_range(nm, &lo, &hi))
    Rf_error("unknown option '%s'", nm);
  return nm;
}

SEXP zusat_option_bounds(SEXP name) {
  if (TYPEOF(name) != STRSXP || XLENGTH(name) != 1 ||
      STRING_ELT(name, 0) == NA_STRING)
    Rf_error("option name must be a single string");
  int lo, hi;
  if (!zusat_option_range(CHAR(STRING_ELT(name, 0)), &lo, &hi))
    return R_NilValue;
  SEXP out = PROTECT(Rf_allocVector(INTSXP, 2));
  INTEGER(out)[0] = lo;
  INTEGER(out)[1] = hi;
  UNPROTECT(1);
  return out;
}

SEXP zusat_set_option(SEXP xptr, SEXP name, SEXP value) {
  zusat_handle *h = handle_from(xptr);
  const char *nm = option_name(name);
  if (TYPEOF(value) != INTSXP || XLENGTH(value) != 1 ||
      INTEGER(value)[0] == NA_INTEGER)
    Rf_error("option value must be a single integer");
  int lo, hi;
  zusat_option_range(nm, &lo, &hi);
  int v = INTEGER(value)[0];
  /* CaDiCaL would clamp silently, leaving a stored value the caller never
     asked for. The R layer checks first so the message is its own. */
  if (v < lo || v > hi)
    Rf_error("option '%s' must be between %d and %d", nm, lo, hi);
  /* Solver::set requires state CONFIGURING for everything except the four
     reporting options. The R layer checks first so the message names the
     option; this is the last line of defence. */
  enter(h);
  ccadical_set_option(h->solver, nm, v);
  leave(h);
  return Rf_ScalarInteger(ccadical_get_option(h->solver, nm));
}

SEXP zusat_get_option(SEXP xptr, SEXP name) {
  CCaDiCaL *s = solver_from(xptr);
  return Rf_ScalarInteger(ccadical_get_option(s, option_name(name)));
}

/* ------------------------------------------------------------------ */
/* Resource limits, constraints and root-level facts                   */

SEXP zusat_limit(SEXP xptr, SEXP name, SEXP value) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(name) != STRSXP || XLENGTH(name) != 1)
    Rf_error("limit name must be a single string");
  if (TYPEOF(value) != INTSXP || XLENGTH(value) != 1 ||
      INTEGER(value)[0] == NA_INTEGER)
    Rf_error("limit value must be a single integer");
  /* ccadical_limit drops the bool that says whether the name was known, so
     an unrecognised name is silently ignored and the solve runs unbounded.
     The R layer checks the name before we get here. */
  const char *nm = CHAR(STRING_ELT(name, 0));
  enter(h);
  ccadical_limit(h->solver, nm, INTEGER(value)[0]);
  leave(h);
  /* Recorded, because CaDiCaL forgets limits after every solve and code that
     solves repeatedly -- sat_solutions() -- has to apply them again (#63). */
  for (int i = 0; i < 6; i++) {
    if (strcmp(nm, limit_names[i]) == 0) {
      h->limits_set |= 1u << i;
      h->limit_value[i] = INTEGER(value)[0];
    }
  }
  return R_NilValue;
}

/* The limits set since the last solve, as a named integer vector. */
SEXP zusat_limits_pending(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);
  int n = 0;
  for (int i = 0; i < 6; i++)
    if (h->limits_set & (1u << i)) n++;
  SEXP out = PROTECT(Rf_allocVector(INTSXP, n));
  SEXP names = PROTECT(Rf_allocVector(STRSXP, n));
  for (int i = 0, k = 0; i < 6; i++) {
    if (h->limits_set & (1u << i)) {
      INTEGER(out)[k] = h->limit_value[i];
      SET_STRING_ELT(names, k, Rf_mkChar(limit_names[i]));
      k++;
    }
  }
  Rf_setAttrib(out, R_NamesSymbol, names);
  UNPROTECT(2);
  return out;
}

/* The pending limits, as zusat_limits_pending() gives them, taken off the
   solver: the handle forgets them and CaDiCaL's are reset to the values
   its own reset_limits() uses after a solve. sat_solutions() takes them
   before its first solve and passes them to each, so they are consumed
   even when no solve runs, with `limit = 0` or an interrupt before the
   first (#105). */
SEXP zusat_limits_take(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);
  SEXP out = PROTECT(zusat_limits_pending(xptr));
  if (h->limits_set) {
    static const int unlimited[6] = {-1, -1, 0, 0, -1, 0};
    enter(h);
    for (int i = 0; i < 6; i++)
      ccadical_limit(h->solver, limit_names[i], unlimited[i]);
    leave(h);
    h->limits_set = 0;
  }
  UNPROTECT(1);
  return out;
}

SEXP zusat_constrain(SEXP xptr, SEXP lits) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(lits) != INTSXP)
    Rf_error("constraint must be an integer vector");

  R_xlen_t n = XLENGTH(lits);
  const int *p = INTEGER(lits);
  check_lits(p, n);
  check_proof_owner(h);

  invalidate(h);
  enter(h);
  for (R_xlen_t i = 0; i < n; i++)
    ccadical_constrain(h->solver, p[i]);
  ccadical_constrain(h->solver, 0); /* terminate the constraint clause */
  leave(h);
  h->constraint_pending = 1;

  return R_NilValue;
}

/* CaDiCaL forgets a constraint once a solve has used it, so code that
   solves repeatedly -- sat_solutions() -- has to know one is waiting, or
   every solve after the first runs without it. */
SEXP zusat_constraint_pending(SEXP xptr) {
  return Rf_ScalarLogical(handle_from(xptr)->constraint_pending != 0);
}

SEXP zusat_constraint_failed(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);
  if (h->last_status != 20)
    Rf_error("sat_constraint_failed() needs a solve that returned \"unsat\"");
  return Rf_ScalarLogical(ccadical_constraint_failed(h->solver) != 0);
}

SEXP zusat_fixed(SEXP xptr, SEXP lits) {
  CCaDiCaL *s = solver_from(xptr);
  if (TYPEOF(lits) != INTSXP)
    Rf_error("lits must be an integer vector");

  R_xlen_t n = XLENGTH(lits);
  const int *p = INTEGER(lits);
  check_lits(p, n);

  SEXP out = PROTECT(Rf_allocVector(LGLSXP, n));
  int *op = LOGICAL(out);

  for (R_xlen_t i = 0; i < n; i++) {
    /* 1 = implied true, -1 = implied false, 0 = not yet decided */
    int f = ccadical_fixed(s, p[i]);
    op[i] = (f == 0) ? NA_LOGICAL : (f > 0);
  }
  UNPROTECT(1);
  return out;
}

SEXP zusat_simplify(SEXP xptr) {
  zusat_handle *h = handle_from(xptr);

  /* Inprocessing polls the terminator from two dozen modules, so a long
     simplify is interruptible on the same terms as a solve. */
  check_proof_owner(h);
  invalidate(h);
  enter(h);
  h->interrupted = 0;
  ccadical_set_terminate(h->solver, &h->interrupted, terminate_cb);
  int res = ccadical_simplify(h->solver);
  ccadical_set_terminate(h->solver, NULL, NULL);
  leave(h);
  h->constraint_pending = 0;
  h->limits_set = 0;

  if (h->interrupted)
    sat_condition("zusmt_sat_interrupted", "simplify interrupted");

  h->last_status = res;
  h->concludable = 1;

  const char *status;
  switch (res) {
    case 10: status = "sat";     break;
    case 20: status = "unsat";   break;
    default: status = "unknown"; break;
  }
  return Rf_mkString(status);
}

SEXP zusat_n_clauses(SEXP xptr) {
  /* irredundant() counts the original (non-learnt) clauses still active --
     the closest CaDiCaL offers to "how big is the formula". Learnt clauses
     are deliberately excluded: they are an artefact of search, not input. */
  double n = (double) ccadical_irredundant(solver_from(xptr));
  return Rf_ScalarReal(n);
}

/* Declare variables 1..n without adding a clause, so later encodings
   allocate their auxiliaries above them. */
SEXP zusat_reserve(SEXP xptr, SEXP n) {
  zusat_handle *h = handle_from(xptr);
  if (TYPEOF(n) != INTSXP || XLENGTH(n) != 1 || INTEGER(n)[0] == NA_INTEGER)
    Rf_error("number of variables must be a single integer");
  int want = INTEGER(n)[0];
  if (want < 0 || want > ZUSAT_MAX_VAR)
    Rf_error("number of variables must be between 0 and %d", ZUSAT_MAX_VAR);
  int have = ccadical_vars(h->solver);
  if (want > have) {
    check_proof_owner(h);
    invalidate(h);
    enter(h);
    ccadical_declare_more_variables(h->solver, want - have);
    leave(h);
  }
  return Rf_ScalarInteger(ccadical_vars(h->solver));
}

SEXP zusat_n_vars(SEXP xptr) {
  return Rf_ScalarInteger(ccadical_vars(solver_from(xptr)));
}

SEXP zusat_signature(void) {
  return Rf_mkString(ccadical_signature());
}
