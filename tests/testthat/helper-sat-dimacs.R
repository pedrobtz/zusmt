# Helpers for test-dimacs.R. Kept out of the test file so they exist whatever
# order shuffled tests run in.

write_lines_to_temp <- function(...) {
  path <- tempfile(fileext = ".cnf")
  writeLines(c(...), path)
  path
}

write_bytes_to_temp <- function(bytes) {
  path <- tempfile(fileext = ".cnf")
  writeBin(bytes, path)
  path
}

file_bytes <- function(path) {
  readBin(path, "raw", file.size(path))
}

# A chain of n binary clauses, large enough that cutting its compressed form
# in half leaves a stream that still decodes to many whole clauses.
chain_cnf <- function(n) {
  paste0(
    sprintf("p cnf %d %d\n", n + 1L, n),
    paste(sprintf("%d -%d 0", seq_len(n), seq_len(n) + 1L), collapse = "\n"),
    "\n"
  )
}

# The compression formats R's file() opens transparently, which read_dimacs()
# must therefore read or refuse, never read in part. zstd only where this R
# was built with it.
dimacs_compressions <- function() {
  zstd <- tryCatch(
    {
      memCompress(charToRaw("x"), "zstd")
      TRUE
    },
    error = function(e) FALSE
  )
  c("gzip", "bzip2", "xz", if (zstd) "zstd")
}

compress_to_temp <- function(text, type) {
  path <- tempfile(fileext = ".cnf")
  con <- switch(
    type,
    gzip = gzfile(path, "wb"),
    bzip2 = bzfile(path, "wb"),
    xz = xzfile(path, "wb"),
    zstd = get("zstdfile", baseenv())(path, "wb")
  )
  writeLines(text, con, sep = "")
  close(con)
  path
}

# A UTF-8 LC_CTYPE this machine can set, or NA.
utf8_ctype <- function() {
  old <- Sys.getlocale("LC_CTYPE")
  on.exit(Sys.setlocale("LC_CTYPE", old))
  for (ctype in c("C.UTF-8", "en_US.UTF-8", "en_GB.UTF-8", ".UTF-8")) {
    set <- suppressWarnings(Sys.setlocale("LC_CTYPE", ctype))
    if (nzchar(set) && isTRUE(l10n_info()[["UTF-8"]])) {
      return(ctype)
    }
  }
  NA_character_
}

# read_dimacs() under LC_CTYPE = ctype: the formula, or the classes of the
# condition it raised, so results from two locales can be compared whole.
read_dimacs_in <- function(path, ctype) {
  withr::local_locale(c(LC_CTYPE = ctype))
  tryCatch(
    read_dimacs(path),
    error = function(e) class(e),
    warning = function(w) c("warning", conditionMessage(w))
  )
}
