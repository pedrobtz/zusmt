#' Read a formula from a DIMACS CNF file
#'
#' DIMACS is the format every SAT solver and benchmark set speaks, so this is
#' usually how a real problem arrives.
#'
#' The parser is deliberately lenient about the things files in the wild
#' actually do:
#'
#' * clauses may span several lines, and several clauses may share one;
#' * the `p cnf` header is not required, and its counts are not trusted --
#'   plenty of files disagree with themselves, and the clauses are the truth;
#' * a final clause missing its terminating `0` is still read;
#' * a `%` line ends the file, which is what SATLIB benchmarks use. Without
#'   this the `0` that follows it would be read as an empty clause and turn
#'   every SATLIB instance unsatisfiable.
#'
#' It is strict about what can only be corruption. A file compressed with
#' gzip, bzip2, xz or zstd (where R supports zstd) is decompressed, and must
#' decode completely: a truncated or damaged stream is an error, not the
#' clauses before the damage. So is a gzip or bzip2 file with anything after
#' its first stream, such as a second one appended to it (decompress those
#' first). A NUL byte anywhere is an error too.
#'
#' The file is read as bytes, so the result does not depend on the session's
#' locale. Comments may be in any encoding, since they are skipped unread;
#' outside them, only ASCII whitespace separates tokens. A UTF-8 byte order
#' mark at the start of the file is skipped.
#'
#' Every error `read_dimacs()` raises has class `zusmt_dimacs_error`, under
#' `zusmt_error`, and one of `zusmt_dimacs_missing` (no such file),
#' `zusmt_dimacs_corrupt` (a compressed stream that does not decode),
#' `zusmt_dimacs_nul`, `zusmt_dimacs_bad_token` (anything but a decimal
#' integer outside comments) or `zusmt_dimacs_literal_range` (a literal beyond
#' the maximum variable index).
#'
#' @param path Path to a `.cnf` file, which may be compressed.
#' @return A list of integer vectors, one per clause, suitable for
#'   [sat_solve()] or [sat_solver()].
#' @seealso [write_dimacs()]
#' @export
#' @examples
#' f <- tempfile(fileext = ".cnf")
#' write_dimacs(list(c(1, 2), c(-1, 3)), f)
#' read_dimacs(f)
#' sat_solve(read_dimacs(f))
read_dimacs <- function(path) {
  check_path(path)
  if (!file.exists(path)) {
    dimacs_error("zusmt_dimacs_missing", sprintf("no such file: %s", path))
  }
  bytes <- dimacs_bytes(path)
  # readLines() ended a line at a NUL and hid the warning, so "1 <NUL> 0" lost
  # its 0 and joined the next clause. No DIMACS text contains one.
  nul <- match(as.raw(0L), bytes)
  if (!is.na(nul)) {
    dimacs_error(
      "zusmt_dimacs_nul",
      sprintf(
        "%s is not a DIMACS file: it has a NUL at byte %s",
        basename(path),
        format(nul, scientific = FALSE)
      )
    )
  }
  # Some editors on Windows begin a UTF-8 file with a byte order mark. It
  # used to be read under UTF-8 and refused under C; it is skipped in both.
  if (
    length(bytes) >= 3L &&
      identical(bytes[1:3], as.raw(c(0xef, 0xbb, 0xbf)))
  ) {
    bytes <- bytes[-(1:3)]
  }

  # DIMACS is bytes, so every pattern matches bytes. [[:space:]] and [0-9]
  # follow the session's locale: under UTF-8 a latin1 comment was refused
  # and under C a BOM was. Spelled-out ASCII classes and useBytes do not.
  # PCRE, because TRE is many times slower here. Lines end at LF, CRLF or a
  # lone CR, as for readLines(); the empty lines CRLF leaves are harmless.
  space <- "[ \t\n\v\f\r]"
  lines <- unlist(strsplit(
    strsplit(rawToChar(bytes), "\n", fixed = TRUE, useBytes = TRUE)[[1]],
    "\r",
    fixed = TRUE,
    useBytes = TRUE
  ))

  # SATLIB instances end with a "%" line followed by a stray 0; everything
  # from there on is trailer, not formula.
  stop_at <- which(
    grepl(paste0("^", space, "*%"), lines, perl = TRUE, useBytes = TRUE)
  )
  if (length(stop_at)) {
    lines <- if (stop_at[1] == 1L) {
      character()
    } else {
      lines[seq_len(stop_at[1] - 1L)]
    }
  }

  comment <- grepl(
    paste0("^", space, "*[cp]"),
    lines,
    perl = TRUE,
    useBytes = TRUE
  )
  lines <- lines[!comment]
  if (!length(lines)) {
    return(list())
  }

  tokens <- unlist(
    strsplit(lines, paste0(space, "+"), perl = TRUE, useBytes = TRUE)
  )
  tokens <- tokens[nzchar(tokens)]
  if (!length(tokens)) {
    return(list())
  }

  # DIMACS literals are decimal integers. as.numeric() alone also accepts
  # "0x10" and "1e3", which no DIMACS tool writes, so a corrupt file would
  # read as a different formula rather than fail.
  numeral <- grepl(
    "^[-+]?[0123456789]+$",
    tokens,
    perl = TRUE,
    useBytes = TRUE
  )
  if (!all(numeral)) {
    bad <- tokens[!numeral][1]
    dimacs_error(
      "zusmt_dimacs_bad_token",
      sprintf(
        "%s is not a DIMACS file: unexpected token '%s'",
        basename(path),
        show_token(bad)
      )
    )
  }
  values <- as.numeric(tokens)
  # Range-checked before as.integer(), which would otherwise turn an oversized
  # literal into NA with only a coercion warning -- the file would appear to
  # read, and the failure would surface later from sat_add() with no mention
  # of which file or token caused it.
  if (any(!is.finite(values)) || any(abs(values) > max_var())) {
    bad <- values[!is.finite(values) | abs(values) > max_var()][1]
    dimacs_error(
      "zusmt_dimacs_literal_range",
      sprintf(
        "%s contains literal %s, beyond the maximum variable index %d",
        basename(path),
        format(bad, scientific = FALSE),
        max_var()
      )
    )
  }
  values <- as.integer(values)

  ends <- which(values == 0L)
  # A file whose last clause is not terminated is still readable.
  if (!length(ends) || ends[length(ends)] != length(values)) {
    ends <- c(ends, length(values) + 1L)
  }
  starts <- c(1L, utils::head(ends, -1L) + 1L)

  clauses <- Map(
    function(from, to) {
      if (to <= from) integer() else values[seq(from, to - 1L)]
    },
    starts,
    ends
  )

  # Drop the names Map() attaches, so the result is a plain list.
  unname(clauses)
}

# The file's bytes, decompressed when they begin with a compression format's
# magic number, as file() would decompress them for readLines(). Unlike
# readLines(), a stream that does not decode completely is an error: a
# truncated gzip simply ended there, and the clauses before the cut read as
# the whole formula.
dimacs_bytes <- function(path) {
  bytes <- read_all_bytes(file(path, "rb"))
  type <- compression_of(bytes)
  if (is.na(type)) {
    return(bytes)
  }

  corrupt <- function(why) {
    dimacs_error(
      "zusmt_dimacs_corrupt",
      sprintf("%s is not a complete %s stream: %s", basename(path), type, why)
    )
  }
  # No one reader checks every format, so each format uses one that does.
  # memDecompress() checks bzip2's CRCs and zstd's frames, but returns a
  # truncated xz stream in part, and on gzip it sizes its buffer from the
  # file's own trailer and can retry for minutes on a damaged stream. The xz
  # connection checks xz; gzip has a check of its own below.
  decode <- function(expr) {
    tryCatch(
      expr,
      error = function(e) corrupt(conditionMessage(e)),
      warning = function(w) corrupt(conditionMessage(w))
    )
  }
  out <- decode(
    switch(
      type,
      gzip = read_all_bytes(gzfile(path, "rb")),
      xz = read_all_bytes(xzfile(path, "rb")),
      memDecompress(bytes, type)
    )
  )

  if (type == "gzip" && !gzip_trailer_matches(bytes, out)) {
    corrupt(paste(
      "its length or CRC is not the one it records:",
      "it is cut short, damaged, or has a second member"
    ))
  }
  if (type == "bzip2") {
    # memDecompress() decodes only the first bzip2 stream and ignores what
    # follows, so a second one appended to the file would be dropped without
    # a word. The connection reads every stream but checks none, so the two
    # must agree.
    streamed <- decode(read_all_bytes(bzfile(path, "rb")))
    if (!identical(streamed, out)) {
      corrupt("it has more after its first stream; decompress it first")
    }
  }
  out
}

# The gzip connection checks a member's CRC only when it reaches the member's
# end, so a stream cut short, or damaged so that it never ends, reads in part
# with no warning. A gzip file ends with the CRC-32 and the length, modulo
# 2^32, of what it holds. R's only CRC-32 is the one gzfile() writes, so the
# decoded bytes are compressed again, at the fastest level, and the two
# trailers compared. A second member, which the connection reads, fails too:
# the trailer is the last member's alone.
gzip_trailer_matches <- function(bytes, out) {
  if (length(bytes) < 18L) {
    return(FALSE)
  }
  again <- tempfile(fileext = ".gz")
  on.exit(unlink(again))
  con <- gzfile(again, "wb", compression = 1L)
  writeBin(out, con)
  close(con)
  recorded <- utils::tail(bytes, 8L)
  identical(utils::tail(read_all_bytes(file(again, "rb")), 8L), recorded)
}

compression_of <- function(bytes) {
  starts <- function(magic) {
    length(bytes) >= length(magic) &&
      identical(bytes[seq_along(magic)], as.raw(magic))
  }
  if (starts(c(0x1f, 0x8b))) {
    "gzip"
  } else if (starts(c(0x42, 0x5a, 0x68))) {
    "bzip2"
  } else if (starts(c(0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00))) {
    "xz"
  } else if (
    starts(c(0x28, 0xb5, 0x2f, 0xfd)) &&
      "zstd" %in% eval(formals(memDecompress)$type)
  ) {
    # Where R has no zstd, file() did not decompress it either, and the
    # bytes are refused as text.
    "zstd"
  } else {
    NA_character_
  }
}

read_all_bytes <- function(con) {
  on.exit(close(con))
  chunks <- list()
  repeat {
    chunk <- readBin(con, "raw", 1048576L)
    if (!length(chunk)) {
      break
    }
    chunks[[length(chunks) + 1L]] <- chunk
  }
  do.call(c, c(list(raw()), chunks))
}

# A token as a message can show it whatever its bytes, and in any locale:
# printable ASCII as itself, every other byte as \xNN, and cut short.
show_token <- function(token) {
  bytes <- charToRaw(token)
  long <- length(bytes) > 40L
  if (long) {
    bytes <- bytes[seq_len(40L)]
  }
  code <- as.integer(bytes)
  shown <- ifelse(
    code >= 0x20 & code <= 0x7e & code != 0x5c,
    vapply(bytes, rawToChar, character(1)),
    sprintf("\\x%02x", code)
  )
  paste0(paste(shown, collapse = ""), if (long) "...")
}

dimacs_error <- function(class, message) {
  stop(errorCondition(
    message,
    class = c(class, "zusmt_dimacs_error", "zusmt_error"),
    call = NULL
  ))
}

#' Write a formula to a DIMACS CNF file
#'
#' The file is the same bytes in every locale and on every platform: comments
#' are written in UTF-8, and lines end in a line feed.
#'
#' @param x A list of clauses, as accepted by [sat_add()].
#' @param path Path to write to.
#' @param comment Optional character vector written as `c` comment lines at
#'   the top of the file. An element containing line breaks becomes several
#'   comment lines, so a comment can never be read back as formula.
#' @return `path`, invisibly.
#' @seealso [read_dimacs()]
#' @export
#' @examples
#' f <- tempfile(fileext = ".cnf")
#' write_dimacs(list(c(1, 2), c(-1, 3)), f, comment = "an example")
#' cat(readLines(f), sep = "\n")
write_dimacs <- function(x, path, comment = NULL) {
  check_formula(x, "a list of clauses")
  check_path(path)
  if (!is.null(comment)) {
    if (!is.character(comment) || anyNA(comment)) {
      stop("`comment` must be a character vector without NA", call. = FALSE)
    }
    # To UTF-8 first: writeLines() translated each comment to the session's
    # encoding, so a C session wrote "caf\u00e9" as "caf<U+00E9>".
    comment <- enc2utf8(comment)
    comment <- unlist(lapply(strsplit(comment, "\r\n|\r|\n"), function(z) {
      if (length(z)) z else ""
    }))
  }
  clauses <- as_clauses(x)

  n_vars <- if (length(clauses)) {
    max(
      0L,
      vapply(
        clauses,
        function(cl) {
          if (length(cl)) max(abs(cl)) else 0L
        },
        integer(1)
      )
    )
  } else {
    0L
  }

  header <- c(
    if (!is.null(comment)) paste("c", comment),
    sprintf("p cnf %d %d", n_vars, length(clauses))
  )
  body <- vapply(
    clauses,
    function(cl) paste(c(cl, 0L), collapse = " "),
    character(1)
  )

  # A binary connection, so Windows writes "\n" rather than "\r\n", and
  # useBytes, so the UTF-8 is written as it is rather than translated.
  con <- file(path, "wb")
  on.exit(close(con))
  writeLines(enc2utf8(c(header, body)), con, useBytes = TRUE)
  invisible(path)
}

check_path <- function(path) {
  if (!is.character(path) || length(path) != 1L || is.na(path)) {
    stop("`path` must be a single file path", call. = FALSE)
  }
  invisible(path)
}
