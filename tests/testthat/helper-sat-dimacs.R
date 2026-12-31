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
# must therefore read or refuse, never read in part. zstd needs R >= 4.5.
dimacs_compressions <- function() {
  types <- c("gzip", "bzip2", "xz")
  if ("zstd" %in% eval(formals(memDecompress)$type)) {
    types <- c(types, "zstd")
  }
  types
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
