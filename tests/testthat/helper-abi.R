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
# solvers'.
is_std_symbol <- function(syms) {
  grepl("^_Z(GV)?(T[ISVT]|Z)?N?K?(St|9__gnu_cxx)", syms)
}
