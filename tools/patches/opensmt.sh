#!/bin/sh
# Rewrite the vendored OpenSMT tree so it can live inside R.
#
# `R CMD check` inspects the shared object for symbols that a package must not
# have: writes to stdout/stderr, the system RNG, and calls that terminate the
# process. Upstream is a command-line solver and uses all three, so the choice
# is to patch it or to fail the check -- and since these have to be re-applied
# at every version bump, they are rules in a script rather than edits in a
# diff. Each rule asserts that it changed something: if a bump makes one a
# no-op, this fails rather than silently leaving the call site behind.
#
# Run by tools/vendor.sh, after the import and the parser generation.
set -eu

here=$(cd "$(dirname "$0")/../.." && pwd)
vendor="${here}/src/vendor/opensmt"

[ -d "${vendor}" ] || { echo "ERROR: ${vendor} missing; run tools/vendor.sh" >&2; exit 1; }

# sed -i is spelled differently on BSD and GNU; do it by hand instead.
edit() { # file, sed-expression
  _f="$1"
  _e="$2"
  sed "${_e}" "${_f}" > "${_f}.patched"
  mv "${_f}.patched" "${_f}"
}

patch_exact() { # file, sed-expression, description
  _f="${vendor}/$1"
  [ -f "${_f}" ] || { echo "ERROR: $1 not found" >&2; exit 1; }
  before=$(shasum -a 256 "${_f}" | cut -d' ' -f1)
  edit "${_f}" "$2"
  after=$(shasum -a 256 "${_f}" | cut -d' ' -f1)
  [ "${before}" != "${after}" ] || { echo "ERROR: no-op patch: $1 ($3)" >&2; exit 1; }
  echo "      $1: $3"
}

# Replace one function whole: the lines from the one equal to <first> through
# the next one equal to <last>. <first> must occur once and the block must be
# exactly ${blocks}/<name>.old, so an upstream change to it fails the re-vendor
# instead of being overwritten; it becomes ${blocks}/<name>.new. Lines are
# compared as strings, never as patterns. The blocks are written by plain
# here-documents: inside $(...) the shells disagree about quotes and
# parentheses in the text, and C++ is full of both.
# replace_block <file> <first> <last> <name> <description>
blocks=$(mktemp -d)
trap 'rm -rf "${blocks}"' EXIT
replace_block() {
  _f="${vendor}/$1"
  [ -f "${_f}" ] || { echo "ERROR: $1 not found" >&2; exit 1; }
  _n=$(FIRST="$2" awk '$0 == ENVIRON["FIRST"] { n++ } END { print n + 0 }' "${_f}")
  [ "${_n}" -eq 1 ] || { echo "ERROR: $1: '$2' occurs ${_n} times, not once ($5)" >&2; exit 1; }
  _now=$(FIRST="$2" LAST="$3" awk '
    $0 == ENVIRON["FIRST"] { on = 1 }
    on { print }
    on && $0 == ENVIRON["LAST"] { exit }' "${_f}")
  [ "${_now}" = "$(cat "${blocks}/$4.old")" ] ||
    { echo "ERROR: $1: the block at '$2' is not the one this rule replaces ($5); re-derive it" >&2; exit 1; }
  FIRST="$2" LAST="$3" BLOCK="${blocks}/$4.new" awk '
    $0 == ENVIRON["FIRST"] { on = 1; while ((getline line < ENVIRON["BLOCK"]) > 0) print line; next }
    on { if ($0 == ENVIRON["LAST"]) on = 0; next }
    { print }' "${_f}" > "${_f}.patched"
  mv "${_f}.patched" "${_f}"
  echo "      $1: $5"
}

# Apply an expression across every file matching a grep pattern, and report
# how many files changed. rule <name> <grep-ere> <sed-ere>
rule() {
  _name="$1"
  _match="$2"
  _expr="$3"
  _n=0
  for f in $(grep -rlE "${_match}" "${vendor}" --include='*.cc' --include='*.h' 2>/dev/null || true); do
    before=$(shasum -a 256 "${f}" | cut -d' ' -f1)
    edit "${f}" "${_expr}"
    after=$(shasum -a 256 "${f}" | cut -d' ' -f1)
    [ "${before}" = "${after}" ] || _n=$((_n + 1))
  done
  if [ "${_n}" -eq 0 ]; then
    echo "ERROR: rule '${_name}' changed nothing -- upstream moved, re-derive it" >&2
    exit 1
  fi
  echo "    ${_name}: ${_n} files"
}

echo "==> patching the vendored tree for R"

# 1. Console output. std::cout/std::cerr become ostreams writing through
#    Rprintf/REprintf, so '<<' chains keep working untouched.
rule 'std::cout -> zusmt::rout()' 'std::cout' 's/std::cout/zusmt::rout()/g'
rule 'std::cerr -> zusmt::rerr()' 'std::cerr' 's/std::cerr/zusmt::rerr()/g'

# 2. C-style output. The leading character class avoids snprintf/vsnprintf,
#    whose names end in printf; there is no std::printf in this tree.
rule 'printf -> Rprintf' '(^|[^_[:alnum:]])printf[[:space:]]*\(' \
  's/\([^_[:alnum:]]\)printf[[:space:]]*(/\1Rprintf(/g; s/^printf[[:space:]]*(/Rprintf(/g'
# fprintf(stderr, ...) only. The remaining fprintf calls write to a real FILE*
# (proof output), and rewriting those would send a file to the console.
rule 'fprintf(stderr -> REprintf' 'fprintf[[:space:]]*\([[:space:]]*stderr[[:space:]]*,' \
  's/fprintf[[:space:]]*([[:space:]]*stderr[[:space:]]*,[[:space:]]*/REprintf(/g'

#    And let the solver say when it is reporting an error, rather than having
#    the R layer search the transcript for "(error". Interpret already
#    distinguishes the two cases with its `error` argument; a successful
#    (echo "(error ...)") does not, and would otherwise be rejected as a
#    failure.
patch_exact api/Interpret.cc \
  's|^void Interpret::notify_formatted(bool error, const char\* fmt_str, ...) const {|void Interpret::notify_formatted(bool error, const char* fmt_str, ...) const {\n    if (error) zusmt::note_error();  /* zusmt: see r_compat.h */|' \
  'notify_formatted(): record that an error was reported'

# 3. The system RNG. Both call sites are heuristic tie-breaks in interpolation
#    and proof transformation, not anything a user seeds.
rule 'rand -> zusmt::pseudo_rand' '(^|[^_[:alnum:]])rand[[:space:]]*\(\)' \
  's/\([^_[:alnum:]]\)rand[[:space:]]*()/\1zusmt::pseudo_rand()/g'
rule 'srand -> zusmt::pseudo_srand' '(^|[^_[:alnum:]])srand[[:space:]]*\(' \
  's/\([^_[:alnum:]]\)srand[[:space:]]*(/\1zusmt::pseudo_srand(/g; s/^srand[[:space:]]*(/zusmt::pseudo_srand(/g'

# 4. Process termination. These are targeted rather than a blanket rule
#    because Interpret has a *method* named exit(), and rewriting that would
#    not compile.
echo "    exit()/abort() -> zusmt::fatal(), per call site:"
patch_exact tsolvers/lasolver/Simplex.cc \
  's/^[[:space:]]*exit(1);/    zusmt::fatal("bundled solver: inconsistent bound in Simplex::overBound");/' \
  'exit(1) after an assertion'
patch_exact common/numbers/FastRational.h \
  's/if (value < 1) abort()/if (value < 1) zusmt::fatal("bundled solver: non-positive value where positive required")/' \
  'abort() in CHECK_POSITIVE'
patch_exact api/DimacsParser.h \
  's/exit(3);/zusmt::fatal("bundled solver: malformed DIMACS input");/g' \
  'exit(3) on malformed input'

# The generated lexer terminates on a syntax error and on its own internal
# fatal path. Patched here because vendor.sh regenerates it, so an edit to
# the .ll upstream would not survive.
patch_exact parsers/smt2new/smt2newlexer.cc \
  's/exit( YY_EXIT_FAILURE );/zusmt::fatal("bundled solver: lexer fatal error");/; s/exit(1); }/zusmt::fatal("SMT-LIB syntax error"); }/; s/exit( 1 ); }/zusmt::fatal("SMT-LIB syntax error"); }/' \
  'exit() in the flex skeleton and error rules'

#    The parser reports syntax errors through Rprintf, which goes straight to
#    the console. The R API captures the solver's output so it can raise a
#    condition instead (zusmt::begin_capture), and that only sees the ostream
#    shims -- so a syntax error printed this way leaked to the console
#    alongside the R error raised for it. Routing it through zusmt::rerr()
#    puts it where the capture can find it.
patch_exact parsers/smt2new/smt2newparser.cc \
  's|Rprintf("At interactive input: %s\\n", s);|zusmt::rerr() << "At interactive input: " << s << "\\n";|; s|Rprintf( "At line %d: %s\\n", locp->first_line, s );|zusmt::rerr() << "At line " << locp->first_line << ": " << s << "\\n";|' \
  'parser errors via rerr(), so the R API can capture them'

# 5. The stdout/stderr FILE* symbols themselves. R CMD check looks for these
#    in the shared object, so rewriting the calls that use them is not enough;
#    the remaining references have to go too.
echo "    stdout/stderr FILE* references:"
#    The same line is also the tree's only GNU named-variadic macro, and
#    clang -pedantic reports `args...` and `, ## args` as significant
#    warnings, which fails the check on CRAN's clang container. __VA_OPT__ is
#    standard C++20 and this package already compiles as C++20.
patch_exact common/ReportUtils.h \
  's/#define reportf(format, args...) ( fflush(stdout), REprintf(format, ## args), fflush(stderr) )/#define reportf(format, ...) ( REprintf(format __VA_OPT__(,) __VA_ARGS__) )/' \
  'reportf: drop fflush, and use __VA_OPT__ rather than the GNU comma-paste'
patch_exact smtsolvers/CoreSMTSolver.cc \
  's|^\([[:space:]]*\)fflush(stderr);|\1/* fflush(stderr) dropped: output goes through REprintf */|' \
  'fflush(stderr) after a progress line'
#    flex initialises the reentrant scanner to stdin/stdout. Never read:
#    Smt2newContext::init_scanner() always calls yyset_in() or
#    yy_scan_string() and returns -1 when given neither, and ECHO (the only
#    user of yyout) no longer writes (rule 27).
patch_exact parsers/smt2new/smt2newlexer.cc \
  's/yyin = stdin;/yyin = NULL;  \/* zusmt: set by yyset_in(); never read *\//; s/yyout = stdout;/yyout = NULL;  \/* zusmt: ECHO does not write (rule 27) *\//' \
  'yyin = stdin / yyout = stdout defaults'

#    A class-scope `thread_local` of non-trivial type does not link on mingw.
#    mpz_class needs dynamic initialisation, so the compiler emits a TLS init
#    wrapper; on ELF that wrapper is COMDAT and the linker folds the copies,
#    but GCC targeting PE-COFF emits it without COMDAT linkage, so all 28
#    translation units that touch FastRational contribute a definition and ld
#    rejects every one after the first. The member on the line above, `pool`,
#    proves it is the thread_local and not `inline static`: same storage
#    class, same 28 users, links fine.
#    Moving it inside the accessor keeps the per-thread semantics upstream
#    asked for while confining access to the function body, so no
#    externally-visible wrapper is emitted. `temp` is named in exactly one
#    other place -- the accessor itself -- so this reaches every use.
patch_exact common/numbers/FastRational.h \
  '/^    inline static thread_local mpz_class temp;$/d; s|inline static mpz_ptr mpz() { return temp.get_mpz_t(); }|inline static mpz_ptr mpz() { static thread_local mpz_class temp; return temp.get_mpz_t(); }|' \
  'TLS: move thread_local into the accessor, so mingw emits no TLS wrapper'

# 6. POSIX headers that Windows does not have. Upstream targets Linux and
#    macOS; mingw has neither <sys/resource.h> nor <sys/wait.h>, and the
#    Windows build fails at the first file that includes Timer.h.
echo "    Windows portability:"
patch_exact common/Timer.h \
  's|#include <sys/resource.h>|#include <r_rusage.h>|' \
  'sys/resource.h -> the getrusage() shim'
patch_exact common/SystemQueries.h \
  's|#include <sys/resource.h>|#include <r_rusage.h>|' \
  'sys/resource.h -> the getrusage() shim'
#    On macOS and FreeBSD memUsed() runs `ps` through popen()/pclose(), which
#    R CMD check rejects and tests/testthat/test-abi.R looks for in the built
#    object. It feeds only the "Memory used" lines of proof transformation at
#    verbosity 2, and is already a stub returning 0 on every other platform
#    (Windows, for one), so that branch is deleted and macOS takes the stub.
patch_exact common/SystemQueries.h \
  '/^#elif defined(__FreeBSD__) || defined(__OSX__) || defined(__APPLE__)$/,/^#else \/\/ stub/{/^#else/!d;}' \
  'memUsed(): drop the popen() of ps on macOS and FreeBSD'
#    Both <sys/wait.h> includes are vestigial: neither file calls fork(),
#    wait(), waitpid() or anything else from it.
patch_exact tsolvers/THandler.cc \
  '/#include <sys\/wait.h>/d' \
  'drop unused sys/wait.h'
patch_exact tsolvers/egraph/UFInterpolator.cc \
  '/#include <sys\/wait.h>/d' \
  'drop unused sys/wait.h'

# 7. The one libgmpxx C++ symbol. gmpxx's operator<<(ostream&, mpq) is the
#    only thing this package used from the *library* rather than the header,
#    and it is compiled against whichever C++ standard library built libgmpxx.
#    On a libc++ toolchain linking a libstdc++-built libgmpxx (CRAN's clang23
#    container, FreeBSD, mixed setups) it does not resolve and the .so fails
#    to load with an undefined symbol. get_str() is header-only -- it calls
#    the C __gmpq_get_str -- and prints identically in base 10, so this drops
#    the ABI dependency instead of working around it.
echo "    libgmpxx ABI:"
patch_exact common/numbers/FastRational.cc \
  's|out << (sign?"(- ":"") << mpq_c << (sign?")":"");|out << (sign?"(- ":"") << mpq_c.get_str() << (sign?")":"");|; s|^        out << mpq;|        out << mpq_class(mpq).get_str();|' \
  'stream mpq via get_str() rather than gmpxx operator<<'

# 8. Windows is LLP64: long is 32 bits there, 64 on Linux and macOS.
#    getMpq() asserts sizeof(long) == 8 and then casts both parts of the
#    word-sized representation through long. The assert is not paranoia --
#    `den` is a uint32_t, and on a 32-bit signed long a denominator above
#    INT32_MAX converts to a negative value, which would silently produce a
#    wrong rational rather than fail. But num/den are int32_t/uint32_t, so
#    they fit exactly once each goes through the matching signedness, and the
#    two-argument mpq_class constructor takes mpz_class -- which has a ctor
#    for unsigned long. So: fix the hazard the assert was guarding, rather
#    than deleting the guard and hoping.
echo "    LLP64 (Windows long is 32-bit):"
patch_exact common/numbers/FastRational.h \
  '/static_assert(sizeof(long) == 8);/d; s|return mpq_class{static_cast<long>(num), static_cast<long>(den)};|return mpq_class{static_cast<long>(num), static_cast<unsigned long>(den)};|' \
  'getMpq(): denominator through unsigned long, not long'
#    The same width difference one file over, without a correctness hazard
#    behind it: PolynomialT::size() is declared std::size_t and defined
#    unsigned long -- one type on LP64, two on LLP64, where the definition
#    then matches no declaration. poly.size() already returns std::size_t and
#    was being narrowed on the way out.
patch_exact common/polynomials/Polynomial.h \
  's/^unsigned long PolynomialT<VarType>::size() const {/std::size_t PolynomialT<VarType>::size() const {/' \
  'size(): definition must say std::size_t, not unsigned long'

#    Under LTO, GCC's value-range propagation cannot see that `newsize` only
#    ever holds an entry of the positive `primes[]` table, concludes it could
#    be negative, and reports the resulting conversion as an allocation of
#    18446744073709551615 bytes -- (size_t)-1 -- which R CMD check promotes to
#    a WARNING. CRAN runs an LTO flavour, so this arrives in a submission
#    report otherwise.
#    A cast would silence the diagnostic while leaving the same conversion;
#    the guard makes the range provable instead. It is unreachable in fact,
#    which is the point: it tells the compiler what the table already
#    guarantees.
patch_exact minisat/mtl/Map.h \
  's|        table = new vec<Pair>\[newsize\];|        if (newsize <= 0) newsize = primes[0];  /* zusmt: bound for -Walloc-size-larger-than under LTO */\n        table = new vec<Pair>[newsize];|; s|        table = new std::vector<Pair>\[newsize\];|        if (newsize <= 0) newsize = primes[0];  /* zusmt: bound for -Walloc-size-larger-than under LTO */\n        table = new std::vector<Pair>[newsize];|' \
  'Map.h: bound newsize so LTO value-range analysis can see it is positive'

# 9. The only rule here that changes what the solver DOES, rather than what it
#    can compile against or where it writes. Everything above keeps upstream's
#    behaviour and makes it portable or R-safe; this one gives the search a
#    reason to stop that upstream never had.
echo "    interruptibility:"
#    okContinue() is the solver's own
#    termination check, called from the innermost loop, and it already ends
#    the search by returning false -- unwinding normally through every
#    destructor. Asking about a pending R interrupt in the same place gets
#    interruptibility with upstream's own control flow, rather than a longjmp
#    across C++ frames, which would skip those destructors and leak the
#    solver's heap. check() then returns s_Undef, and the boundary raises the
#    interrupt in R once no C++ frame is left.
#
#    should_stop() asks about a solve deadline too. Upstream has no timeout --
#    :timeout is not one of its options, so (set-option :timeout n) is
#    accepted and ignored -- and one belongs at the same point for the same
#    reason: it must end the search by unwinding, not by stopping it.
patch_exact smtsolvers/CoreSMTSolver.cc \
  's|^    return not opensmt::stop;|    return not opensmt::stop and not zusmt::should_stop();|' \
  'okContinue(): also stop on a pending interrupt or an expired deadline'


# 10. Functions that are POSIX or GNU rather than standard, and one signature
#    that only mismatches under LLP64. All found by the Windows leg.
echo "    POSIX/GNU functions absent on Windows:"
#    dprintf() writes to a file descriptor, so it is both absent on mingw and
#    a direct write to fd 2 that R forbids. Rule 2 did not catch it: the 'd'
#    in front of printf is alphanumeric, which is exactly what stops that
#    rule from mangling snprintf.
rule 'dprintf(STDERR_FILENO -> REprintf' 'dprintf[[:space:]]*\([[:space:]]*STDERR_FILENO[[:space:]]*,' \
  's/dprintf[[:space:]]*([[:space:]]*STDERR_FILENO[[:space:]]*,[[:space:]]*/REprintf(/g'
#    asprintf() is a GNU extension (15 call sites in 8 files). The shim
#    implements it with vsnprintf and malloc, and is used on every platform so
#    the call sites behave the same everywhere rather than only being fixed
#    where they failed to compile.
#    The '_' in the negated class is load-bearing, as it is in rule 2: it
#    keeps this off NumberUtils.h's gmp_asprintf(), which is GMP's own and
#    perfectly portable. Rewriting that would break a working call.
rule 'asprintf -> zusmt::alloc_printf' '(^|[^_:[:alnum:]])asprintf[[:space:]]*\(' \
  's/\([^_:[:alnum:]]\)asprintf[[:space:]]*(/\1zusmt::alloc_printf(/g; s/^asprintf[[:space:]]*(/zusmt::alloc_printf(/g'

# 11. Make the shim visible. Prepending the include is more portable than a
#    -include compiler flag and shows up in the diff.
echo "==> adding the shim include where it is needed"
n=0
for f in $(grep -rlE 'zusmt::(rout|rerr|fatal|pseudo_rand|pseudo_srand|alloc_printf|interrupt_requested|should_stop)|Rprintf|REprintf' "${vendor}" --include='*.cc' --include='*.h' 2>/dev/null || true); do
  grep -q '#include <r_compat.h>' "${f}" && continue
  printf '#include <r_compat.h>\n' > "${f}.patched"
  cat "${f}" >> "${f}.patched"
  mv "${f}.patched" "${f}"
  n=$((n + 1))
done
echo "    shim include added to ${n} files"

# 12. A crash, not a portability problem. Setting :produce-unsat-cores after
#    the solver exists segfaults R -- reproduced from the public API, and the
#    only order this package can produce, because smt_solver() runs set-logic
#    at construction.
#
#    produce_proof() is defined as "produce_inter or produce_unsat_cores or
#    produce_proofs", but the SAT solver allocates its ResolutionProof once,
#    in its constructor, from that same predicate. Setting the option later
#    flips the predicate with no proof to go with it, and getResolutionProof()
#    guards only with assert() -- compiled out under NDEBUG, which is how R
#    builds packages. It binds a reference to a null pointer and
#    UnsatCoreBuilder walks it.
#
#    Upstream already knows this class of option cannot move: the predicate
#    below lists produce_inter and produce_proofs for exactly this reason. It
#    just omits produce_unsat_cores, which is the entire bug. Adding it makes
#    the late set-option fail the way :produce-interpolants already does --
#    "Option cannot be changed at this point" -- instead of killing the
#    session. C_solver_new() sets the option before set-logic, which is
#    before setUsedForInitiliazation(), so the supported path still works.
echo "==> closing the unsat-core crash"
patch_exact options/SMTConfig.h \
  's@strcmp(o_name, o_produce_proofs) == 0@& || strcmp(o_name, o_produce_unsat_cores) == 0@' \
  'isPreInitializationOption(): :produce-unsat-cores cannot move either'

# 13. A wrong answer, not a crash. QF_IDL and QF_RDL are decided by
#    STPSolver, whose parseRef() reads every atom as a difference constraint
#    (<= c (+ x (* -1 y))) and checks that only with assert() -- compiled out
#    under NDEBUG, as R builds. Given (< (+ x y) z) it read a coefficient and a
#    variable out of whatever the term table held, and the solver answered
#    "sat" with a model violating the input, or "unsat" for a satisfiable one.
#
#    src/solver.cc refuses such assertions before they reach the solver; this
#    is the backstop behind it, so that any atom that slips past is an error
#    rather than a silently wrong answer. The shape is src/difference_logic.h,
#    the same predicate the front-end check uses, so the two cannot disagree.
echo "==> difference logic: refuse atoms the solver cannot read"
patch_exact tsolvers/stpsolver/STPSolver_implementations.hpp \
  's|^#include "Converter.h"$|#include "Converter.h"\
#include <difference_logic.h>  /* zusmt: patch rule 13 */|; s|^typename STPSolver<T>::ParsedPTRef STPSolver<T>::parseRef(PTRef ref) const {$|&\
    if (not logic.isLeq(ref) or not zusmt::dl_inequality(logic, ref, false)) { /* zusmt: patch rule 13 */\
        throw ApiException("an atom that is not a difference constraint reached the difference-logic solver: " + logic.printTerm(ref));\
    }|' \
  'parseRef(): throw on a non-difference atom instead of misreading it'

# 14. The two lexer error rules print with Rprintf and then call
#    zusmt::fatal(). Rule 4's parser fix does not reach them: Rprintf goes
#    straight to the console, where the R API's capture cannot see it, so an
#    illegal character such as `{` printed its diagnostic and raised a
#    contentless "SMT-LIB syntax error". Through zusmt::rerr() the text lands
#    in the capture and run_script() puts it in the condition.
#
#    They then return YYerror rather than calling rule 4's zusmt::fatal(). An
#    exception thrown from the lexer unwinds through osmt_yyparse() without
#    running the grammar's %destructor rules, so every semantic value on the
#    parser stack leaked -- at least the empty command_list, which valgrind
#    reported as definitely lost. Bison (>= 3.6) treats YYerror from the
#    scanner as a syntax error already reported: no yyerror() call, and with no
#    `error` productions the parse aborts, freeing the stack, and returns 1.
patch_exact parsers/smt2new/smt2newlexer.cc \
  's|{ Rprintf("Syntax error at line %d near %s, \\\\ not allowed inside \| ... \|\\n", yyget_lineno(yyscanner), yyget_text(yyscanner)); zusmt::fatal("SMT-LIB syntax error"); }|{ zusmt::rerr() << "Syntax error at line " << yyget_lineno(yyscanner) << " near " << yyget_text(yyscanner) << ", \\\\ not allowed inside \| ... \|\\n"; return YYerror; }|; s|{ Rprintf( "Syntax error at line %d near %s\\n", yyget_lineno(yyscanner), yyget_text(yyscanner) ); zusmt::fatal("SMT-LIB syntax error"); }|{ zusmt::rerr() << "Syntax error at line " << yyget_lineno(yyscanner) << " near " << yyget_text(yyscanner) << "\\n"; return YYerror; }|' \
  'lexer syntax errors via rerr(), returned to the parser as YYerror'

# 15. flex 2.6.4's yy_scan_buffer() -- under yy_scan_string() -- allocates the
#    buffer state and never sets yy_bs_lineno, which is yylineno for a
#    reentrant scanner. Every token's location (YY_USER_ACTION) and every
#    syntax error's "at line N" read that uninitialised int; valgrind reports
#    it once rule 14 streams it. A file-backed scanner gets its line set by
#    yy_init_buffer(); the string-backed one has to be told.
echo "==> lexer: start the line count of a string scanner at 1"
patch_exact parsers/smt2new/smt2newlexer.cc \
  's|^        yy_scan_string(ib, scanner);$|&\
        yyset_lineno(1, scanner); /* zusmt: patch rule 15 */|' \
  'init_scanner(): yyset_lineno(1) after yy_scan_string()'

# 16. The one C++20 ranges algorithm compiled under NDEBUG. libc++ 14 -- the
#    rchk image's, LLVM 14 on Ubuntu 22.04 -- has no std::ranges::any_of, so
#    the package did not build there and rchk analysed nothing. The iterator
#    form is the same call on every standard library. (Model.cc's
#    std::ranges::all_of sits inside an assert() and is compiled out.)
echo "==> std::ranges::any_of -> std::any_of (libc++ 14)"
patch_exact logics/ArithLogic.cc \
  's|std::ranges::any_of(poly, |std::any_of(poly.begin(), poly.end(), |' \
  'polyToPTRefSubstitution(): iterator-pair any_of for libc++ 14'

# 17. Trailing arrays declared with a zero bound. Seven classes (Sort, Pterm,
#    Symbol, Enode, IteToSwitch's Node, Clause, TargetVarList) are allocated in
#    a RegionAllocator with their elements laid out after the fixed fields,
#    and name that tail with `T x[0]`. ISO C++ forbids a zero-size array, so
#    GCC's -Wpedantic reports each one as a significant warning at install --
#    which fails R CMD check under the r-actions container-makevars (gcc16) and
#    on Windows, where the runner adds -pedantic too. Clang accepts the idiom
#    silently, which is why only those legs failed.
#    The layout is the point and cannot move: sizes are computed as
#    sizeof(Class) plus the tail, so `[1]` or a flexible array member (also
#    ISO-forbidden) would change them. `__extension__` is the documented way to
#    say that a GNU extension is meant; it is a keyword that GCC and clang both
#    accept, not a diagnostic pragma, and it changes no code.
echo "    zero-size trailing arrays (GCC -Wpedantic):"
patch_exact sorts/SSort.h \
  's/^    SRef args\[0\];/    __extension__ SRef args[0];  \/* zusmt: patch rule 17 *\//' \
  'Sort::args'
patch_exact pterms/Pterm.h \
  's/^    PTRef args\[0\];/    __extension__ PTRef args[0];  \/* zusmt: patch rule 17 *\//' \
  'Pterm::args'
patch_exact symbols/Symbol.h \
  '/\/\/ This has to be the last/{n;s/^    union {$/    __extension__ union {  \/* zusmt: patch rule 17 *\//;}' \
  'Symbol::args'
patch_exact tsolvers/egraph/Enode.h \
  's/^    ERef args\[0\];/    __extension__ ERef args[0];  \/* zusmt: patch rule 17 *\//' \
  'Enode::args'
patch_exact itehandler/IteToSwitch.h \
  's/^    Tail tail\[0\];/    __extension__ Tail tail[0];  \/* zusmt: patch rule 17 *\//' \
  'Node::tail'
patch_exact minisat/core/SolverTypes.h \
  's/^    union { Lit lit; float act; uint32_t abs; CRef rel; } data\[0\];/    __extension__ union { Lit lit; float act; uint32_t abs; CRef rel; } data[0];  \/* zusmt: patch rule 17 *\//' \
  'Clause::data'
patch_exact logics/SubstLoopBreaker.h \
  's/^    union { SNRef s; PTRef t; } vars\[0\];/    __extension__ union { SNRef s; PTRef t; } vars[0];  \/* zusmt: patch rule 17 *\//' \
  'TargetVarList::vars'

# 18. A crash on deep input (#93). The parser is iterative, but four functions
#    recurse once per level of the syntax tree or of a term: building a term
#    (parseTerm) or a sort (sortFromASTNode) from the tree, and printing a term
#    (printTerm_, pp), which unsat cores, interpolants and get-value reach. No
#    fixed depth is safe for them -- a level costs from about 128 bytes (-O2)
#    to about 4 KB (gcc ASan with LTO), and a chain of define-funs builds a
#    term of any depth from text three levels deep -- so each now starts by
#    asking the stack guard (zusmt::check_stack() in src/r_compat.h), which
#    throws a classed condition_error before the stack runs out. Upstream
#    catches only ApiException and std::logic_error, so it unwinds to the R
#    boundary. printTerm_ is virtual; ArithLogic's override ends in
#    Logic::printTerm_, so every level still passes the check. Rules 20 to 26
#    cover the rest of the recursion (#96); ConfValue's constructor, guarded
#    here at first, is iterative under rule 22. Re-audit all of them at each
#    bump: a new recursive function needs a line in one of these rules.
echo "==> the C stack guard on the recursive functions"
for f in api/Interpret.cc logics/Logic.cc; do
  grep -q '^#include <r_compat.h>$' "${vendor}/${f}" ||
    { echo "ERROR: ${f} no longer includes r_compat.h (rule 11); rule 18 needs it" >&2; exit 1; }
done
patch_exact api/Interpret.cc \
  's|^PTRef Interpret::parseTerm(const ASTNode& term, LetRecords& letRecords) {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 18 */|' \
  'parseTerm(): check the C stack first'
patch_exact api/Interpret.cc \
  's|^SRef Interpret::sortFromASTNode(ASTNode const & node) const {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 18 */|' \
  'sortFromASTNode(): check the C stack first'
patch_exact logics/Logic.cc \
  's|^std::string Logic::printTerm_(PTRef tr, bool ext, bool safe) const {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 18 */|' \
  'Logic::printTerm_(): check the C stack first'
patch_exact logics/Logic.cc \
  's|^std::string Logic::pp(PTRef tr) const {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 18 */|' \
  'Logic::pp(): check the C stack first'

# 19. The syntax tree's destructor recursed once per level too, and a
#    destructor may neither overflow nor throw. ~ASTNode now frees the tree
#    from a work list: each node's children are taken from it (skipping null
#    ones, which run_script() leaves where it freed a command early) before
#    it is deleted, so no delete recurses. The work list allocates, so running
#    out of memory while freeing a tree calls std::terminate; recursing
#    crashed on any deep tree. The block is compared whole before it is
#    replaced, so an upstream change to it fails the re-vendor. The newline
#    that ends the sed expression is load-bearing: without it BSD sed writes
#    the text with no newline and GNU sed with one, and the trees differ.
echo "==> an iterative syntax-tree destructor"
astnode_old=$(cat <<'BLOCK'
      ~ASTNode() {
          if (children) {
              for (auto ci = children->begin(); ci != children->end(); ci++) {
                  delete *ci;
              };
              delete children;
          }
          free(val);
      }
BLOCK
)
astnode_now=$(sed -n '/^      ~ASTNode() {$/,/^      }$/p' "${vendor}/options/SMTConfig.h")
[ "${astnode_now}" = "${astnode_old}" ] ||
  { echo "ERROR: ~ASTNode in options/SMTConfig.h is not the one rule 19 replaces; re-derive it" >&2; exit 1; }
patch_exact options/SMTConfig.h \
  '/^      ~ASTNode() {$/,/^      }$/c\
\      ~ASTNode() {  /* zusmt: patch rule 19 -- iterative, so a deep tree cannot overflow the stack */\
\          std::vector<ASTNode *> pending;\
\          auto take = [&pending](std::vector<ASTNode *> *& list) {\
\              if (list == nullptr) return;\
\              for (ASTNode * child : *list) if (child != nullptr) pending.push_back(child);\
\              delete list;\
\              list = nullptr;\
\          };\
\          take(children);\
\          while (not pending.empty()) {\
\              ASTNode * node = pending.back();\
\              pending.pop_back();\
\              take(node->children);\
\              delete node;  /* its children are gone, so this does not recurse */\
\          }\
\          free(val);\
\      }
' \
  '~ASTNode(): free the tree from a work list, not by recursion'
grep -q 'zusmt: patch rule 19' "${vendor}/options/SMTConfig.h" ||
  { echo "ERROR: rule 19 did not land in options/SMTConfig.h" >&2; exit 1; }

# 20. The rest of #93's crash (#96). Rule 18 guarded the functions that build
#    and print terms, but a term deep only through define-funs is walked by
#    more of the solver than those. The audit behind rules 20 to 26 took the
#    call graph of every vendored source (clang -emit-llvm at -O0 and -O1, so
#    tail calls are seen), kept each recursive cycle whose depth follows the
#    input, and drove them with deep input under 512 KB to 8 MB stacks.
#    Recursions the solver reaches while checking (smt_check()) are made
#    iterative rather than guarded: a throw from the middle of a check could
#    leave the solver half updated, where an error from printing cannot.
#    The first is Egraph::declareTermRecursively, which declares a term's
#    arguments before the term, once per level, and crashed smt_check() on a
#    define-fun chain 104,000 deep under an 8 MB stack and 12,500 deep under
#    1 MB (a QF_AX store chain crashes in the same frame). It now keeps its
#    own work list of (term, next argument), visiting terms in the same order.
echo "==> iterative walks in place of recursion that deep input reaches"
cat > "${blocks}/egraph.old" <<'BLOCK'
void Egraph::declareTermRecursively(PTRef tr) {
    if (declared.find(tr) != declared.end()) { return; } // already declared
    const Pterm& term = logic.getPterm(tr);
    // declare first the childen and then the current term
    assert(not logic.isIte(tr));
    for (PTRef child : term) {
        declareTermRecursively(child);
    }

    if (enode_store.needsEnode(tr)) {
        // Only mark as declared if declareTerm actually declared the term.  This is important since whether
        // tr needs an enode could change after incremental calls in surprising ways as a result of simplifications.
        declareTerm(tr);
        declared.insert(tr);
    }
}
BLOCK
cat > "${blocks}/egraph.new" <<'BLOCK'
void Egraph::declareTermRecursively(PTRef tr) {  /* zusmt: patch rule 20 -- iterative */
    if (declared.find(tr) != declared.end()) { return; } // already declared
    // declare first the childen and then the current term: a work list of
    // (term, next child) in place of the recursion, in the same order
    std::vector<std::pair<PTRef, int>> pending{{tr, 0}};
    while (not pending.empty()) {
        auto & [current, next] = pending.back();
        assert(not logic.isIte(current));
        if (next < logic.getPterm(current).size()) {
            PTRef const child = logic.getPterm(current)[next++];
            if (declared.find(child) == declared.end()) { pending.push_back({child, 0}); }
            continue;
        }
        PTRef const done = current;
        pending.pop_back();
        if (enode_store.needsEnode(done)) {
            // Only mark as declared if declareTerm actually declared the term.  This is important since whether
            // tr needs an enode could change after incremental calls in surprising ways as a result of simplifications.
            declareTerm(done);
            declared.insert(done);
        }
    }
}
BLOCK
replace_block tsolvers/egraph/EgraphSolver.cc \
  'void Egraph::declareTermRecursively(PTRef tr) {' '}' \
  egraph 'Egraph::declareTermRecursively(): a work list, not recursion'

# 21. Model::evaluate computes a term's value from its arguments' values, once
#    per level, for (get-value). It crashed (get-value) on a Boolean chain
#    20,000 deep under 1 MB. Now a work list of (term, next argument) and a
#    stack of the arguments' values, caching each value as the recursion did.
cat > "${blocks}/model.old" <<'BLOCK'
PTRef Model::evaluate(PTRef term) {
    if (logic.isConstant(term)) { return term; }
    if (hasDerivedVal(term)) { return getDerivedVal(term); }
    if (logic.isVar(term)) {
        if (hasVarVal(term)) { return getVarVal(term); }
        // else - new variable use and remember default value
        PTRef defaultVal = logic.getDefaultValuePTRef(term);
        // cache value and return
        addDerivedVal(term, defaultVal);
        return defaultVal;
    } else {
        // complex term not seen before, compute and store the value
        int size = logic.getPterm(term).size();
        vec<PTRef> nargs;
        for (int i = 0; i < size; ++i) {
            PTRef narg = evaluate(logic.getPterm(term)[i]);
            nargs.push(narg);
        }
        SymRef symbol = logic.getPterm(term).symb();
        PTRef val;
        if (symDef.find(symbol) != symDef.end()) {
            TemplateFunction const & tfun = symDef.at(symbol);
            val = logic.instantiateFunctionTemplate(tfun, nargs);
        } else {
            val = logic.insertTerm(symbol, std::move(nargs));
        }
        assert(val != PTRef_Undef);
        addDerivedVal(term, val);
        return val;
    }
}
BLOCK
cat > "${blocks}/model.new" <<'BLOCK'
PTRef Model::evaluate(PTRef term) {  /* zusmt: patch rule 21 -- iterative */
    // The cases that need no arguments: a constant, a cached value, a variable.
    auto known = [this](PTRef t, PTRef & out) {
        if (logic.isConstant(t)) { out = t; return true; }
        if (hasDerivedVal(t)) { out = getDerivedVal(t); return true; }
        if (logic.isVar(t)) {
            if (hasVarVal(t)) { out = getVarVal(t); return true; }
            // else - new variable use and remember default value
            PTRef defaultVal = logic.getDefaultValuePTRef(t);
            // cache value and return
            addDerivedVal(t, defaultVal);
            out = defaultVal;
            return true;
        }
        return false;
    };
    PTRef val = PTRef_Undef;
    if (known(term, val)) { return val; }
    // complex term not seen before: a work list of (term, next argument) in
    // place of the recursion, the arguments' values on a stack of their own
    std::vector<std::pair<PTRef, int>> pending{{term, 0}};
    std::vector<PTRef> values;
    while (true) {
        auto & [current, next] = pending.back();
        int size = logic.getPterm(current).size();
        if (next < size) {
            PTRef const arg = logic.getPterm(current)[next++];
            PTRef narg = PTRef_Undef;
            if (known(arg, narg)) { values.push_back(narg); }
            else { pending.push_back({arg, 0}); }
            continue;
        }
        vec<PTRef> nargs;
        for (std::size_t i = values.size() - static_cast<std::size_t>(size); i < values.size(); ++i) {
            nargs.push(values[i]);
        }
        values.resize(values.size() - static_cast<std::size_t>(size));
        SymRef symbol = logic.getPterm(current).symb();
        if (symDef.find(symbol) != symDef.end()) {
            TemplateFunction const & tfun = symDef.at(symbol);
            val = logic.instantiateFunctionTemplate(tfun, nargs);
        } else {
            val = logic.insertTerm(symbol, std::move(nargs));
        }
        assert(val != PTRef_Undef);
        addDerivedVal(current, val);
        pending.pop_back();
        if (pending.empty()) { return val; }
        values.push_back(val);
    }
}
BLOCK
replace_block models/Model.cc \
  'PTRef Model::evaluate(PTRef term) {' '}' \
  model 'Model::evaluate(): a work list, not recursion'

# 22. A (set-option) or (set-info) value is a ConfValue, a tree as deep as the
#    s-expression. Building it, copying it, assigning it, printing it
#    ((get-option), (get-info)) and freeing it all recursed. Rule 18 guarded
#    only the first, on the reasoning that the others have smaller frames; at
#    -O2 toString() takes about 356 bytes a level, more than the constructor,
#    so under 1 MB a value 2,799 deep was accepted and crashed get-option. All
#    five are iterative now, through helpers that do one level and queue a
#    list's elements, so any value the parser accepts can be read back and
#    freed, and none needs the guard. The destructor and the others allocate
#    their work lists, so running out of memory while freeing a value calls
#    std::terminate, as rule 19's destructor does.
cat > "${blocks}/confvalue_ast.old" <<'BLOCK'
  ConfValue::ConfValue(const ASTNode& s_expr_n) {
      if (s_expr_n.getType() == SEXPRL_T) {
          type = O_LIST;
          configs = new std::list<ConfValue*>;
          for (auto i = s_expr_n.children->begin(); i != s_expr_n.children->end(); i++)
              configs->push_back(new ConfValue(**i));
      }
      else if (s_expr_n.getType() == SYM_T) {
          type   = O_SYM;
          strval = strdup(s_expr_n.getValue());
      }
      else if (s_expr_n.getType() == SPECC_T) {
          ASTNode& spn = **(s_expr_n.children->begin());
          if (spn.getType() == NUM_T) {
            type = O_NUM;
            numval = atoi(spn.getValue());
          }
          else if (spn.getType() == DEC_T) {
              type = O_DEC;
              char* end;
              decval = strtod(spn.getValue(), &end);
              assert(end != NULL);
          }
          else if (spn.getType() == HEX_T) {
              type = O_HEX;
              std::string tmp(spn.getValue());
              tmp.erase(0,2);
              char* end;
              unumval = strtoul(tmp.c_str(), &end, 16);
              assert(end != NULL);
          }
          else if (spn.getType() == BIN_T) {
              type = O_BIN;
              std::string tmp(spn.getValue());
              tmp.erase(0,2);
              char* end;
              unumval = strtoul(tmp.c_str(), &end, 2);
              assert(end != NULL);
          }
          else if (spn.getType() == STR_T) {
              type = O_STR;
              strval = strdup(spn.getValue());
          }
          else assert(false);
      }
      else if (s_expr_n.getType() == UATTR_T) {
          type = O_ATTR;
          strval = strdup(s_expr_n.getValue());
      }
      else assert(false); //Not implemented
  }
BLOCK
cat > "${blocks}/confvalue_ast.new" <<'BLOCK'
  // zusmt: patch rule 22 -- ConfValue's walkers without recursion (#96).
  // Each helper does one level, queueing a list's elements for its caller's
  // loop, so a value of any depth is built, copied, printed and freed with no
  // more stack than a flat one.
  namespace {
  using ZusmtFromAst = std::vector<std::pair<ConfValue *, ASTNode const *>>;
  using ZusmtCopy = std::vector<std::pair<ConfValue *, ConfValue const *>>;

  // One level of ConfValue(const ASTNode&). A list's elements start empty.
  void zusmtFromAst(ConfValue & v, const ASTNode& s_expr_n, ZusmtFromAst & pending) {
      if (s_expr_n.getType() == SEXPRL_T) {
          v.type = O_LIST;
          v.configs = new std::list<ConfValue*>;
          for (auto i = s_expr_n.children->begin(); i != s_expr_n.children->end(); i++) {
              v.configs->push_back(new ConfValue());
              pending.push_back({v.configs->back(), *i});
          }
      }
      else if (s_expr_n.getType() == SYM_T) {
          v.type   = O_SYM;
          v.strval = strdup(s_expr_n.getValue());
      }
      else if (s_expr_n.getType() == SPECC_T) {
          ASTNode& spn = **(s_expr_n.children->begin());
          if (spn.getType() == NUM_T) {
            v.type = O_NUM;
            v.numval = atoi(spn.getValue());
          }
          else if (spn.getType() == DEC_T) {
              v.type = O_DEC;
              char* end;
              v.decval = strtod(spn.getValue(), &end);
              assert(end != NULL);
          }
          else if (spn.getType() == HEX_T) {
              v.type = O_HEX;
              std::string tmp(spn.getValue());
              tmp.erase(0,2);
              char* end;
              v.unumval = strtoul(tmp.c_str(), &end, 16);
              assert(end != NULL);
          }
          else if (spn.getType() == BIN_T) {
              v.type = O_BIN;
              std::string tmp(spn.getValue());
              tmp.erase(0,2);
              char* end;
              v.unumval = strtoul(tmp.c_str(), &end, 2);
              assert(end != NULL);
          }
          else if (spn.getType() == STR_T) {
              v.type = O_STR;
              v.strval = strdup(spn.getValue());
          }
          else assert(false);
      }
      else if (s_expr_n.getType() == UATTR_T) {
          v.type = O_ATTR;
          v.strval = strdup(s_expr_n.getValue());
      }
      else assert(false); //Not implemented
  }

  // One level of the copy constructor and of assignment, which copy alike.
  void zusmtCopy(ConfValue & v, const ConfValue& other, ZusmtCopy & pending) {
      v.type = other.type;
      if (v.type == O_NUM) v.numval = other.numval;
      else if (v.type == O_STR) v.strval = strdup(other.strval);
      else if (v.type == O_DEC) v.decval = other.decval;
      else if (v.type == O_LIST) {
          v.configs = new std::list<ConfValue*>;
          for (ConfValue * value : *other.configs) {
              v.configs->push_back(new ConfValue());
              pending.push_back({v.configs->back(), value});
          }
      }
      else if (v.type == O_SYM)
          v.strval = strdup(other.strval);
      else if (v.type == O_HEX)
          v.unumval = other.unumval;
      else if (v.type == O_BIN)
          v.unumval = other.unumval;
      else if (v.type == O_ATTR)
          v.strval = strdup(other.strval);
      else if (v.type == O_BOOL)
          v.numval = other.numval;
      else if (v.type == O_EMPTY)
          v.strval = strdup("");
      else assert(false);
  }

  void zusmtCopyAll(ConfValue & v, const ConfValue& other) {
      ZusmtCopy pending;
      zusmtCopy(v, other, pending);
      while (not pending.empty()) {
          auto [to, from] = pending.back();
          pending.pop_back();
          zusmtCopy(*to, *from, pending);
      }
  }

  // One level of the destructor. What it owned is freed or queued, and the
  // value is left owning nothing, so deleting it does not recurse.
  void zusmtRelease(ConfValue & v, std::vector<ConfValue *> & pending) {
      if (v.type == O_STR && v.strval != NULL) {
          free(v.strval);
          v.strval = NULL;
      }
      else if (v.type == O_EMPTY)
          free(v.strval);
      else if (v.type == O_LIST) {
          for (auto * value : *v.configs)
              pending.push_back(value);
          delete v.configs;
      }
      else if (v.type == O_SYM)
          free(v.strval);
      else if (v.type == O_ATTR)
          free(v.strval);
      v.type = O_NUM;
  }
  }  // namespace

  ConfValue::ConfValue(const ASTNode& s_expr_n) {  /* zusmt: patch rule 22 */
      ZusmtFromAst pending;
      zusmtFromAst(*this, s_expr_n, pending);
      while (not pending.empty()) {
          auto [to, from] = pending.back();
          pending.pop_back();
          zusmtFromAst(*to, *from, pending);
      }
  }
BLOCK
replace_block options/SMTConfig.cc \
  '  ConfValue::ConfValue(const ASTNode& s_expr_n) {' '  }' \
  confvalue_ast 'ConfValue(const ASTNode&): one level at a time, with helpers for the rest'
cat > "${blocks}/confvalue_copy.old" <<'BLOCK'
  ConfValue::ConfValue(const ConfValue& other) {
      type = other.type;
      if (type == O_NUM) numval = other.numval;
      else if (type == O_STR) strval = strdup(other.strval);
      else if (type == O_DEC) decval = other.decval;
      else if (type == O_LIST) {
          configs = new std::list<ConfValue*>;
          for (ConfValue * value : *other.configs)
              configs->push_back(new ConfValue(*value));
      }
      else if (type == O_SYM)
          strval = strdup(other.strval);
      else if (type == O_HEX)
          unumval = other.unumval;
      else if (type == O_BIN)
          unumval = other.unumval;
      else if (type == O_ATTR)
          strval = strdup(other.strval);
      else if (type == O_BOOL)
          numval = other.numval;
      else if (type == O_EMPTY)
          strval = strdup("");
      else assert(false);
  }
BLOCK
cat > "${blocks}/confvalue_copy.new" <<'BLOCK'
  ConfValue::ConfValue(const ConfValue& other) {  /* zusmt: patch rule 22 */
      zusmtCopyAll(*this, other);
  }
BLOCK
replace_block options/SMTConfig.cc \
  '  ConfValue::ConfValue(const ConfValue& other) {' '  }' \
  confvalue_copy 'ConfValue(const ConfValue&): iterative'
cat > "${blocks}/confvalue_assign.old" <<'BLOCK'
  ConfValue& ConfValue::operator=(const ConfValue& other)
  {
      type = other.type;
      if (type == O_NUM) numval = other.numval;
      else if (type == O_STR) strval = strdup(other.strval);
      else if (type == O_DEC) decval = other.decval;
      else if (type == O_LIST) {
          configs = new std::list<ConfValue*>;
          for (ConfValue * value : *other.configs)
              configs->push_back(new ConfValue(*value));
      }
      else if (type == O_SYM)
          strval = strdup(other.strval);
      else if (type == O_HEX)
          unumval = other.unumval;
      else if (type == O_BIN)
          unumval = other.unumval;
      else if (type == O_ATTR)
          strval = strdup(other.strval);
      else if (type == O_BOOL)
          numval = other.numval;
      else if (type == O_EMPTY)
          strval = strdup("");
      else assert(false);
      return *this;
  }
BLOCK
cat > "${blocks}/confvalue_assign.new" <<'BLOCK'
  ConfValue& ConfValue::operator=(const ConfValue& other)
  {  /* zusmt: patch rule 22 */
      zusmtCopyAll(*this, other);
      return *this;
  }
BLOCK
replace_block options/SMTConfig.cc \
  '  ConfValue& ConfValue::operator=(const ConfValue& other)' '  }' \
  confvalue_assign 'ConfValue::operator=: iterative'
cat > "${blocks}/confvalue_dtor.old" <<'BLOCK'
  ConfValue::~ConfValue()
  {
      if (type == O_STR && strval != NULL) {
          free(strval);
          strval = NULL;
      }
      else if (type == O_EMPTY)
          free(strval);
      else if (type == O_LIST) {
          for (auto * value : *configs)
              delete value;
          delete configs;
      }
      else if (type == O_SYM)
          free(strval);
      else if (type == O_ATTR)
          free(strval);
  }
BLOCK
cat > "${blocks}/confvalue_dtor.new" <<'BLOCK'
  ConfValue::~ConfValue()
  {  /* zusmt: patch rule 22 */
      std::vector<ConfValue *> pending;
      zusmtRelease(*this, pending);
      while (not pending.empty()) {
          ConfValue * value = pending.back();
          pending.pop_back();
          zusmtRelease(*value, pending);
          delete value;  // it owns nothing now, so this does not recurse
      }
  }
BLOCK
replace_block options/SMTConfig.cc \
  '  ConfValue::~ConfValue()' '  }' \
  confvalue_dtor '~ConfValue(): iterative'
cat > "${blocks}/confvalue_string.old" <<'BLOCK'
  std::string ConfValue::toString() const {
      if (type == O_BOOL)
          return numval == 1 ? "true" : "false";
      if (type == O_STR)
          return strval;
      if (type == O_NUM) {
          return std::to_string(numval);
      }
      if (type == O_EMPTY) {
          return "";
      }
      if (type == O_ATTR) {
          return strval;
      }
      if (type == O_DEC) {
          std::stringstream ss;
          ss << decval;
          return ss.str();
      }
      if (type == O_HEX or type == O_BIN) {
          return std::to_string(unumval);
      }
      if (type == O_SYM) {
          return strval;
      }
      if (type == O_LIST) {
          assert(configs);
          std::stringstream ss;
          ss << "( ";
          for (ConfValue * val : *configs) {
              ss << val->toString() << " ";
          }
          ss << ")";
          return ss.str();
      }
      throw InternalException("Not implemented");
  }
BLOCK
cat > "${blocks}/confvalue_string.new" <<'BLOCK'
  std::string ConfValue::toString() const {  /* zusmt: patch rule 22 */
      if (type == O_BOOL)
          return numval == 1 ? "true" : "false";
      if (type == O_STR)
          return strval;
      if (type == O_NUM) {
          return std::to_string(numval);
      }
      if (type == O_EMPTY) {
          return "";
      }
      if (type == O_ATTR) {
          return strval;
      }
      if (type == O_DEC) {
          std::stringstream ss;
          ss << decval;
          return ss.str();
      }
      if (type == O_HEX or type == O_BIN) {
          return std::to_string(unumval);
      }
      if (type == O_SYM) {
          return strval;
      }
      if (type == O_LIST) {
          assert(configs);
          std::stringstream ss;
          // zusmt: patch rule 22 -- a work list of (list, next element) in
          // place of the recursion; each element is followed by a space
          using Element = std::list<ConfValue*>::const_iterator;
          std::vector<std::pair<std::list<ConfValue*> const *, Element>> pending;
          ss << "( ";
          pending.push_back({configs, configs->cbegin()});
          while (not pending.empty()) {
              auto & [list, next] = pending.back();
              if (next == list->cend()) {
                  ss << ")";
                  pending.pop_back();
                  if (not pending.empty()) { ss << " "; }
                  continue;
              }
              ConfValue const * val = *next++;
              if (val->type == O_LIST) {
                  assert(val->configs);
                  ss << "( ";
                  pending.push_back({val->configs, val->configs->cbegin()});
              } else {
                  ss << val->toString() << " ";
              }
          }
          return ss.str();
      }
      throw InternalException("Not implemented");
  }
BLOCK
replace_block options/SMTConfig.cc \
  '  std::string ConfValue::toString() const {' '  }' \
  confvalue_string 'ConfValue::toString(): iterative'

# 23. The array solver's weak-equivalence graph. A chain of n stores is a path
#    of n nodes, and making a node the representative inverts the path to it,
#    recursively: makeWeakRepresentative() along primary edges,
#    makeIndexedWeakRepresentative() along secondary ones, both once per
#    node, and nothing bounds the chain. Upstream's array solver is slow on
#    long chains (6,000 stores take 45 seconds), so no test reaches the depth
#    where these overflow before rule 20's does; they are fixed because
#    nothing else stops them. Each now collects its path first and inverts it
#    from the far end, which is the order the recursion's returns took;
#    mergeSecondary() and getIndexedRepresentative(), tail-recursive (only
#    -O0 shows the second), are loops.
cat > "${blocks}/array_indexed.old" <<'BLOCK'
void ArraySolver::makeIndexedWeakRepresentative(NodeRef nodeRef) {
    ArrayNode & node = getNode(nodeRef);
    NodeRef secondaryRef = node.secondaryEdge;
    if (secondaryRef != NodeRef_Undef) {
        if (getRoot(getIndexOfPrimaryEdge(secondaryRef)) != getRoot(getIndexOfPrimaryEdge(nodeRef))) {
            node.secondaryEdge = getNode(secondaryRef).primaryEdge;
            makeIndexedWeakRepresentative(nodeRef);
        } else {
            makeIndexedWeakRepresentative(secondaryRef);
            // invert secondary edge
            getNode(secondaryRef).secondaryEdge = nodeRef;
            getNode(secondaryRef).secondaryStore = node.secondaryStore;
            node.secondaryEdge = NodeRef_Undef;
            node.secondaryStore = ERef_Undef;
        }
    }
}
BLOCK
cat > "${blocks}/array_indexed.new" <<'BLOCK'
void ArraySolver::makeIndexedWeakRepresentative(NodeRef nodeRef) {  /* zusmt: patch rule 23 -- iterative */
    // The recursion followed secondary edges, re-pointing those whose primary
    // index differs, then inverted each edge it followed on the way back. So:
    // follow first, then invert from the far end.
    std::vector<NodeRef> path;
    NodeRef current = nodeRef;
    while (true) {
        ArrayNode & node = getNode(current);
        NodeRef secondaryRef = node.secondaryEdge;
        if (secondaryRef == NodeRef_Undef) { break; }
        if (getRoot(getIndexOfPrimaryEdge(secondaryRef)) != getRoot(getIndexOfPrimaryEdge(current))) {
            node.secondaryEdge = getNode(secondaryRef).primaryEdge;
            continue;
        }
        path.push_back(current);
        current = secondaryRef;
    }
    for (auto it = path.rbegin(); it != path.rend(); ++it) {
        ArrayNode & node = getNode(*it);
        NodeRef secondaryRef = node.secondaryEdge;
        // invert secondary edge
        getNode(secondaryRef).secondaryEdge = *it;
        getNode(secondaryRef).secondaryStore = node.secondaryStore;
        node.secondaryEdge = NodeRef_Undef;
        node.secondaryStore = ERef_Undef;
    }
}
BLOCK
replace_block tsolvers/arraysolver/ArraySolver.cc \
  'void ArraySolver::makeIndexedWeakRepresentative(NodeRef nodeRef) {' '}' \
  array_indexed 'ArraySolver::makeIndexedWeakRepresentative(): iterative'
cat > "${blocks}/array_weak.old" <<'BLOCK'
void ArraySolver::makeWeakRepresentative(NodeRef nodeRef) {
    ArrayNode & node = getNode(nodeRef);
    NodeRef parentRef = node.primaryEdge;
    if (parentRef != NodeRef_Undef) {
        makeWeakRepresentative(parentRef);
        // Invert primary edge
        getNode(parentRef).primaryEdge = nodeRef;
        getNode(parentRef).primaryStore = node.primaryStore;
        // Make representative for i-weak equivalence class
        // Information about primary store is needed in "makeIndexedWeakRepresentative"!
        makeIndexedWeakRepresentative(nodeRef);
        node.primaryEdge = NodeRef_Undef;
        node.primaryStore = ERef_Undef;
    }
}
BLOCK
cat > "${blocks}/array_weak.new" <<'BLOCK'
void ArraySolver::makeWeakRepresentative(NodeRef nodeRef) {  /* zusmt: patch rule 23 -- iterative */
    // The recursion went to the root along primary edges and inverted each
    // edge on the way back. So: collect the path, then invert from the root.
    std::vector<NodeRef> path;
    for (NodeRef current = nodeRef; getNode(current).primaryEdge != NodeRef_Undef; current = getNode(current).primaryEdge) {
        path.push_back(current);
    }
    for (auto it = path.rbegin(); it != path.rend(); ++it) {
        ArrayNode & node = getNode(*it);
        NodeRef parentRef = node.primaryEdge;
        // Invert primary edge
        getNode(parentRef).primaryEdge = *it;
        getNode(parentRef).primaryStore = node.primaryStore;
        // Make representative for i-weak equivalence class
        // Information about primary store is needed in "makeIndexedWeakRepresentative"!
        makeIndexedWeakRepresentative(*it);
        node.primaryEdge = NodeRef_Undef;
        node.primaryStore = ERef_Undef;
    }
}
BLOCK
replace_block tsolvers/arraysolver/ArraySolver.cc \
  'void ArraySolver::makeWeakRepresentative(NodeRef nodeRef) {' '}' \
  array_weak 'ArraySolver::makeWeakRepresentative(): iterative'
cat > "${blocks}/array_merge.old" <<'BLOCK'
void ArraySolver::mergeSecondary(NodeRef nodeRef, NodeRef root, ERef store, std::unordered_set<ERef,ERefHash> && forbiddenIndices) {
    if (nodeRef == root) { return; }
    ArrayNode & node = getNode(nodeRef);
    ERef primaryIndex = getRoot(getIndexOfPrimaryEdge(nodeRef));
    assert(getRoot(primaryIndex) == primaryIndex);
    if (forbiddenIndices.find(primaryIndex) == forbiddenIndices.end() and getIndexedRepresentative(nodeRef, primaryIndex) != root) {
        makeIndexedWeakRepresentative(nodeRef);
        node.secondaryEdge = root;
        node.secondaryStore = store;
    }
    forbiddenIndices.insert(primaryIndex);
    mergeSecondary(node.primaryEdge, root, store, std::move(forbiddenIndices));
}
BLOCK
cat > "${blocks}/array_merge.new" <<'BLOCK'
void ArraySolver::mergeSecondary(NodeRef nodeRef, NodeRef root, ERef store, std::unordered_set<ERef,ERefHash> && forbiddenIndices) {  /* zusmt: patch rule 23 -- a loop */
    while (nodeRef != root) {
        ArrayNode & node = getNode(nodeRef);
        ERef primaryIndex = getRoot(getIndexOfPrimaryEdge(nodeRef));
        assert(getRoot(primaryIndex) == primaryIndex);
        if (forbiddenIndices.find(primaryIndex) == forbiddenIndices.end() and getIndexedRepresentative(nodeRef, primaryIndex) != root) {
            makeIndexedWeakRepresentative(nodeRef);
            node.secondaryEdge = root;
            node.secondaryStore = store;
        }
        forbiddenIndices.insert(primaryIndex);
        nodeRef = node.primaryEdge;
    }
}
BLOCK
replace_block tsolvers/arraysolver/ArraySolver.cc \
  'void ArraySolver::mergeSecondary(NodeRef nodeRef, NodeRef root, ERef store, std::unordered_set<ERef,ERefHash> && forbiddenIndices) {' '}' \
  array_merge 'ArraySolver::mergeSecondary(): a loop'
cat > "${blocks}/array_indexed_rep.old" <<'BLOCK'
    NodeRef getIndexedRepresentative(NodeRef nodeRef, ERef index) const {
        ArrayNode const & node = getNode(nodeRef);
        if (node.primaryEdge == NodeRef_Undef) { return nodeRef; }
        if (getRoot(getIndexOfPrimaryEdge(nodeRef)) != index) { return getIndexedRepresentative(node.primaryEdge, index); }
        if (node.secondaryEdge == NodeRef_Undef) { return nodeRef; }
        return getIndexedRepresentative(node.secondaryEdge, index);
    }
BLOCK
cat > "${blocks}/array_indexed_rep.new" <<'BLOCK'
    NodeRef getIndexedRepresentative(NodeRef nodeRef, ERef index) const {  /* zusmt: patch rule 23 -- a loop */
        while (true) {
            ArrayNode const & node = getNode(nodeRef);
            if (node.primaryEdge == NodeRef_Undef) { return nodeRef; }
            if (getRoot(getIndexOfPrimaryEdge(nodeRef)) != index) { nodeRef = node.primaryEdge; continue; }
            if (node.secondaryEdge == NodeRef_Undef) { return nodeRef; }
            nodeRef = node.secondaryEdge;
        }
    }
BLOCK
replace_block tsolvers/arraysolver/ArraySolver.h \
  '    NodeRef getIndexedRepresentative(NodeRef nodeRef, ERef index) const {' '    }' \
  array_indexed_rep 'ArraySolver::getIndexedRepresentative(): a loop'

# 24. The congruence closure's explanations find a node's root in the
#    explanation forest with path compression, recursively. A forest's paths
#    are as long as the order of the merges makes them, and this runs inside
#    smt_check(). Now it walks to the root and compresses on a second pass,
#    from the root's end as the recursion did, with no allocation when the
#    node or its parent is the root.
cat > "${blocks}/explainer.old" <<'BLOCK'
ERef Explainer::findAndCompress(ERef x) {
    // If x is the root, return x
    if (getEnode(x).getExpRoot() == x) return x;
    // Recurse
    ERef exp_root = findAndCompress(getEnode(x).getExpRoot());
    // Path compression
    if (exp_root != getEnode(x).getExpRoot()) {
        getEnode(x).setExpRoot(exp_root);
        exp_cleanup.push(x);
    }
    return exp_root;
}
BLOCK
cat > "${blocks}/explainer.new" <<'BLOCK'
ERef Explainer::findAndCompress(ERef x) {  /* zusmt: patch rule 24 -- iterative */
    // If x is the root, return x
    if (getEnode(x).getExpRoot() == x) return x;
    // If its parent is, there is nothing to compress
    if (getEnode(getEnode(x).getExpRoot()).getExpRoot() == getEnode(x).getExpRoot()) return getEnode(x).getExpRoot();
    // Find the root, then compress the path from the root's end, as the
    // recursion did on its way back
    std::vector<ERef> path;
    ERef exp_root = x;
    while (getEnode(exp_root).getExpRoot() != exp_root) {
        path.push_back(exp_root);
        exp_root = getEnode(exp_root).getExpRoot();
    }
    // Path compression
    for (auto it = path.rbegin(); it != path.rend(); ++it) {
        if (exp_root != getEnode(*it).getExpRoot()) {
            getEnode(*it).setExpRoot(exp_root);
            exp_cleanup.push(*it);
        }
    }
    return exp_root;
}
BLOCK
replace_block tsolvers/egraph/Explainer.cc \
  'ERef Explainer::findAndCompress(ERef x) {' '}' \
  explainer 'Explainer::findAndCompress(): iterative'

# 25. The Tseitin transformation reads a top-level clause, or the negation of
#    a conjunction, straight into the SAT solver. Its two readers recursed
#    once per nested or (and), which a chain of define-funs nests as deep as
#    it likes. Preprocessing flattens them first on every path tried (20,000
#    levels under 1 MB did not reach them), so these are a backstop for a
#    path that does not. Work lists, pushing children last first so the
#    literals keep their order.
cat > "${blocks}/cnf_clause.old" <<'BLOCK'
void Cnfizer::retrieveClause(PTRef f, vec<Lit> & clause) {
    assert(isLiteral(f) or logic.isOr(f));
    if (isLiteral(f)) {
        clause.push(getOrCreateLiteralFor(f));
    } else if (logic.isOr(f)) {
        Pterm const & t = logic.getPterm(f);
        for (PTRef tr : t) {
            retrieveClause(tr, clause);
        }
    }
}
BLOCK
cat > "${blocks}/cnf_clause.new" <<'BLOCK'
void Cnfizer::retrieveClause(PTRef f, vec<Lit> & clause) {  /* zusmt: patch rule 25 -- iterative */
    assert(isLiteral(f) or logic.isOr(f));
    // A work list in place of the recursion; children are pushed last first,
    // so the literals come out in the same order
    vec<PTRef> pending;
    pending.push(f);
    while (pending.size() > 0) {
        PTRef current = pending.last();
        pending.pop();
        if (isLiteral(current)) {
            clause.push(getOrCreateLiteralFor(current));
        } else if (logic.isOr(current)) {
            Pterm const & t = logic.getPterm(current);
            for (int i = t.size() - 1; i >= 0; --i) {
                pending.push(t[i]);
            }
        }
    }
}
BLOCK
replace_block cnfizers/Cnfizer.cc \
  'void Cnfizer::retrieveClause(PTRef f, vec<Lit> & clause) {' '}' \
  cnf_clause 'Cnfizer::retrieveClause(): a work list'
cat > "${blocks}/cnf_conjuncts.old" <<'BLOCK'
void Cnfizer::retrieveConjuncts(PTRef f, vec<PTRef> & conjuncts) {
    assert(isLiteral(f) or logic.isAnd(f));
    if (isLiteral(f)) {
        conjuncts.push(f);
    } else {
        Pterm const & t = logic.getPterm(f);
        for (PTRef tr : t) {
            retrieveConjuncts(tr, conjuncts);
        }
    }
}
BLOCK
cat > "${blocks}/cnf_conjuncts.new" <<'BLOCK'
void Cnfizer::retrieveConjuncts(PTRef f, vec<PTRef> & conjuncts) {  /* zusmt: patch rule 25 -- iterative */
    assert(isLiteral(f) or logic.isAnd(f));
    // A work list in place of the recursion; children are pushed last first,
    // so the conjuncts come out in the same order
    vec<PTRef> pending;
    pending.push(f);
    while (pending.size() > 0) {
        PTRef current = pending.last();
        pending.pop();
        if (isLiteral(current)) {
            conjuncts.push(current);
        } else {
            Pterm const & t = logic.getPterm(current);
            for (int i = t.size() - 1; i >= 0; --i) {
                pending.push(t[i]);
            }
        }
    }
}
BLOCK
replace_block cnfizers/Cnfizer.cc \
  'void Cnfizer::retrieveConjuncts(PTRef f, vec<PTRef> & conjuncts) {' '}' \
  cnf_conjuncts 'Cnfizer::retrieveConjuncts(): a work list'

# 26. The rest of the recursion that deep input reaches is printing or
#    interpolating, where an error leaves nothing half done, so rule 18's
#    guard is enough: printing the syntax tree of a (get-value) term
#    (printAstTermNode), printing a sort (SStore::printSort, as deep as an
#    Array sort's text), the interpolant simplifications that
#    :simplify-interpolants turns on (BoolRewriting.cc), and the UF
#    interpolator's walks over the congruence graph (Irec, Iprime, Brec and
#    their Swap twins, which a define-fun chain makes as deep as the chain).
#    Audited and left alone: ASTNode::print (nothing calls it),
#    Tableau::normalizeRow (rows are flat sums, so it recurses at most once),
#    ArithLogic::mkNeg (the same), and the sorts, std::map destructors and
#    introsorts, which recurse by the logarithm of a size.
echo "==> the C stack guard on the remaining recursive printers and interpolators"
for f in sorts/SStore.h simplifiers/BoolRewriting.cc; do
  grep -q '^#include <r_compat.h>$' "${vendor}/${f}" && continue
  { printf '#include <r_compat.h>\n'; cat "${vendor}/${f}"; } > "${vendor}/${f}.patched"
  mv "${vendor}/${f}.patched" "${vendor}/${f}"
  echo "      ${f}: include r_compat.h for the guard"
done
for f in api/Interpret.cc tsolvers/egraph/UFInterpolator.cc; do
  grep -q '^#include <r_compat.h>$' "${vendor}/${f}" ||
    { echo "ERROR: ${f} no longer includes r_compat.h (rule 11); rule 26 needs it" >&2; exit 1; }
done
patch_exact api/Interpret.cc \
  's|^void printAstTermNode(ASTNode const & astNode) {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|' \
  'printAstTermNode(): check the C stack first'
patch_exact sorts/SStore.h \
  's|^    std::string printSort(SRef sr) const {$|&\
        zusmt::check_stack();  /* zusmt: patch rule 26 */|' \
  'SStore::printSort(): check the C stack first'
patch_exact simplifiers/BoolRewriting.cc \
  '/^PTRef _simplifyUnderAssignment(Logic & logic, PTRef root,$/,/^) {$/s|^) {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|' \
  '_simplifyUnderAssignment(): check the C stack first'
patch_exact simplifiers/BoolRewriting.cc \
  's|^void walkDFS(PTRef node, std::unordered_set<PTRef, PTRefHash> & visited, std::vector<PTRef>& order, Logic & logic) {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|' \
  'walkDFS(): check the C stack first'
patch_exact simplifiers/BoolRewriting.cc \
  '/^PTRef simplifyUnderAssignment_Aggressive(PTRef node, Logic & logic, std::unordered_map<PTRef, PTRef, PTRefHash> const & dominators,$/,/^        ) {$/s|^        ) {$|&\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|' \
  'simplifyUnderAssignment_Aggressive(): check the C stack first'
for fn in 'Iprime(const path_t & pi)' 'IprimeSwap(const path_t & pi)' \
          'Irec(const path_t & p, std::map<path_t, PTRef> & cache)' \
          'IrecSwap(const path_t & p, std::map<path_t, PTRef> & cache)'; do
  patch_exact tsolvers/egraph/UFInterpolator.cc \
    "s|^UFInterpolator::${fn} {\$|&\\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|" \
    "UFInterpolator::${fn%%(*}(): check the C stack first"
done
for fn in 'Brec(const path_t & p, std::vector<path_t> & b_premise_set, std::set<path_t> & cache)' \
          'BrecSwap(const path_t & p, std::vector<path_t> & a_premise_set, std::set<path_t> & cache)'; do
  patch_exact tsolvers/egraph/UFInterpolator.cc \
    "s|^void UFInterpolator::${fn} {\$|&\\
    zusmt::check_stack();  /* zusmt: patch rule 26 */|" \
    "UFInterpolator::${fn%%(*}(): check the C stack first"
done
[ "$(grep -c 'zusmt: patch rule 26' "${vendor}/tsolvers/egraph/UFInterpolator.cc")" -eq 6 ] ||
  { echo "ERROR: rule 26 did not guard all six UFInterpolator walks" >&2; exit 1; }

# 27. A lone backslash in a string literal crashed R (#101). The lexer's
#    string state has rules for \" and \\ but none for a backslash before
#    anything else, so flex's default rule took it and ECHOed it to yyout,
#    which the rule above leaves NULL. INITIAL and the quoted-symbol state
#    match every character, so a string is the only place the default rule
#    runs. ECHO now puts the text into the string, so "a\b" is the three
#    characters SMT-LIB 2.6 says it is, and src/solver.cc's check_nesting()
#    reads strings the same way.
echo "==> lexer: a lone backslash in a string is itself"
patch_exact parsers/smt2new/smt2newlexer.cc \
  's|^#define ECHO do { if (fwrite( yytext, (size_t) yyleng, 1, yyout )) {} } while (0)$|#define ECHO do { for (int zusmt_i = 0; zusmt_i < yyleng; ++zusmt_i) yyextra->insertBuf(yytext[zusmt_i]); } while (0)  /* zusmt: patch rule 27 */|' \
  'ECHO: into the string being read, not to yyout'

# A class- or namespace-scope thread_local of non-trivial type is the whole
# mingw link failure above, and a version bump could reintroduce one in a file
# nothing here patches. Cheap to assert, and it needs no linker.
#
# `static` is optional in the pattern on purpose: at namespace scope
# thread_local already implies static storage duration, so `thread_local T x;`
# and C++17's `inline thread_local T x;` emit the same non-COMDAT TLS wrapper
# on mingw without the keyword ever appearing.
#
# What separates the broken shape from the fix is `^[[:space:]]*` -- the
# function-local form sits mid-line, inside the accessor. That is a formatting
# property rather than a language one, but it is one this script controls: the
# rule above writes that accessor as a single line. Reformat it across three
# lines and this guard will fire on correct code.
#
# It is an approximation, and check-mingw.sh --link is the real check: that one
# tests the actual failure rather than a proxy for it. This exists to be fast.
echo "==> checking for class-scope thread_local (does not link on mingw)"
if grep -rnE '^[[:space:]]*(inline[[:space:]]+)?(static[[:space:]]+)?thread_local' \
     "${vendor}" --include='*.cc' --include='*.h'; then
  echo "ERROR: the lines above declare a thread_local at class or namespace scope." >&2
  echo "On mingw each translation unit emits its own TLS init wrapper and the" >&2
  echo "link fails with 'multiple definition of TLS init function'. Move it" >&2
  echo "inside an accessor: static thread_local T x; within the function body." >&2
  exit 1
fi
echo "    none"

# No call that starts a process. SystemQueries.h's macOS branch ran `ps`
# through popen(); the rule in section 6 stubs it, and this keeps one from
# coming back with a version bump. (CaDiCaL's equivalent is the closing guard
# in tools/patches/cadical.sh; tests/testthat/test-abi.R checks the object.)
echo "==> checking for process-spawning calls"
if grep -rnE "(^|[^_[:alnum:]'])(popen|pclose|fork|vfork|execv|execvp|execve|system)[[:space:]]*\\(" \
     "${vendor}" --include='*.cc' --include='*.h'; then
  echo "ERROR: the lines above call a function that starts a process." >&2
  exit 1
fi
echo "    none"
