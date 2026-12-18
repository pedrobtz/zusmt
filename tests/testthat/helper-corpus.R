corpus_files <- function() {
  dir <- system.file("smt2", package = "zusmt")
  # Not skip_if(): a corpus that stops being installed -- a stray
  # .Rbuildignore line, a rename -- is exactly when these tests must fail
  # rather than quietly pass having run nothing.
  if (dir == "" || !dir.exists(dir)) {
    stop("inst/smt2 is not installed; the corpus tests would test nothing")
  }
  list.files(dir, pattern = "\\.smt2$", full.names = TRUE)
}

corpus_header <- function(path, field) {
  lines <- readLines(path, warn = FALSE)
  hit <- grep(paste0("^; *", field, " *:"), lines, value = TRUE)
  if (length(hit) != 1L) {
    stop("file ", basename(path), " must declare exactly one '; ", field, ":' header")
  }
  trimws(sub(paste0("^; *", field, " *:"), "", hit[1]))
}
