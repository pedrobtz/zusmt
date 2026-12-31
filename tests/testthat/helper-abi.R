# Helpers for test-abi.R, kept out of it so that the tests run shuffled.

# The dynamic symbols a shared object defines, as nm prints them (mangled).
exported_symbols <- function(path) {
  sys <- Sys.info()[["sysname"]]
  if (sys == "Linux") {
    out <- system2("nm", c("-D", "--defined-only", shQuote(path)), stdout = TRUE)
  } else if (sys == "Darwin") {
    out <- system2("nm", c("-gU", shQuote(path)), stdout = TRUE)
  } else {
    return(NULL)
  }
  syms <- sub("^.* ", "", out)
  # Mach-O prefixes every C symbol with an underscore.
  if (sys == "Darwin") syms <- sub("^_", "", syms)
  # Linker-defined section markers are not code.
  setdiff(syms, c("", "_edata", "_end", "__bss_start", "_init", "_fini",
                  "__end__", "__bss_start__", "_bss_end__", "__bss_end__"))
}

# Symbols of the C++ standard library itself: anything whose mangled name is
# in namespace std (std:: and libc++'s std::__1::) or __gnu_cxx, including its
# typeinfo, vtables and guard variables. Hidden visibility cannot hide these:
# libstdc++ declares namespace std with default visibility, so instantiations
# of its templates are exported, and libc++ keeps some typeinfo visible on
# purpose. They are the standard library's names, not the package's or the
# solvers'. A member function may carry cv- and ref-qualifiers before the
# namespace (`_ZNKRSt13move_iterator...`, `_ZNRSt8optional...`).
#
# The placement forms of operator new and delete (`_ZnwmPv`, `_ZdlPvS_`) are
# <new>'s inline definitions, emitted out of line by an unoptimised build such
# as `devtools::load_all()`'s. Only those: the replaceable forms (`_Znwm`,
# `_ZdlPv`) would mean the package replaced the global allocator, which is
# not the standard library's name, so they still fail the test.
is_std_symbol <- function(syms) {
  grepl("^_Z(GV)?(T[ISVT]|Z)?N?[rVK]*[RO]?(St|9__gnu_cxx)", syms) |
    grepl("^_Zn[wa][mj]Pv$|^_Zd[la]PvS_$", syms)
}

# The dynamic symbols a shared object needs from elsewhere, as nm prints them,
# without the version suffix glibc adds (`popen@GLIBC_2.2.5`) and, on macOS,
# without the underscore Mach-O puts before every C symbol.
undefined_symbols <- function(path) {
  sys <- Sys.info()[["sysname"]]
  if (sys == "Linux") {
    out <- system2("nm", c("-D", "--undefined-only", shQuote(path)), stdout = TRUE)
  } else if (sys == "Darwin") {
    out <- system2("nm", c("-gu", shQuote(path)), stdout = TRUE)
  } else {
    return(NULL)
  }
  syms <- sub("^.* ", "", out)
  syms <- sub("@.*$", "", syms)
  if (sys == "Darwin") syms <- sub("^_", "", syms)
  syms[nzchar(syms)]
}

# Calls that start a process. CaDiCaL reads compressed files through popen,
# which tools/patches/cadical.sh removes, and R CMD check rejects code that can
# run a command; nothing in this package should need any of these. Exact
# names, so that libc++'s `__throw_system_error` is not mistaken for system().
is_subprocess_symbol <- function(syms) {
  syms %in% c("popen", "pclose", "_popen", "_pclose", "system", "fork",
              "vfork", "execv", "execve", "execvp", "execl", "execle",
              "execlp", "posix_spawn", "posix_spawnp")
}
