test_that("a plain DIMACS file round-trips", {
  clauses <- list(c(1, 2), c(-1, 3), c(-2, -3))
  path <- tempfile(fileext = ".cnf")

  write_dimacs(clauses, path)
  expect_equal(read_dimacs(path), lapply(clauses, as.integer))
})

test_that("the header records the right counts", {
  path <- tempfile(fileext = ".cnf")
  write_dimacs(list(c(1, 2), c(-1, 5)), path)

  header <- grep("^p ", readLines(path), value = TRUE)
  expect_equal(header, "p cnf 5 2")
})

test_that("comments are written and ignored on the way back", {
  path <- tempfile(fileext = ".cnf")
  write_dimacs(list(c(1, 2)), path, comment = c("first", "second"))

  lines <- readLines(path)
  expect_true(any(lines == "c first"))
  expect_true(any(lines == "c second"))
  expect_equal(read_dimacs(path), list(1:2))
})

test_that("clauses may span lines, and lines may hold several clauses", {
  spanning <- write_lines_to_temp("p cnf 3 2", "1 2", "3 0", "-1 -2 0")
  expect_equal(read_dimacs(spanning), list(c(1L, 2L, 3L), c(-1L, -2L)))

  packed <- write_lines_to_temp("p cnf 2 2", "1 2 0 -1 -2 0")
  expect_equal(read_dimacs(packed), list(c(1L, 2L), c(-1L, -2L)))
})

test_that("a missing p header is tolerated", {
  # plenty of files in the wild have none
  path <- write_lines_to_temp("1 2 0", "-1 0")
  expect_equal(read_dimacs(path), list(c(1L, 2L), -1L))
})

test_that("a header disagreeing with the body does not win", {
  # the clauses are the truth; the counts are frequently wrong
  path <- write_lines_to_temp("p cnf 99 99", "1 2 0")
  expect_equal(read_dimacs(path), list(c(1L, 2L)))
})

test_that("an unterminated final clause is still read", {
  path <- write_lines_to_temp("p cnf 2 2", "1 2 0", "-1 -2")
  expect_equal(read_dimacs(path), list(c(1L, 2L), c(-1L, -2L)))
})

test_that("a SATLIB trailer does not become an empty clause", {
  # SATLIB instances end with "%" then "0". Read naively, that 0 terminates an
  # empty clause and turns every one of them unsatisfiable.
  path <- write_lines_to_temp("p cnf 2 1", "1 2 0", "%", "0", "")

  expect_equal(read_dimacs(path), list(c(1L, 2L)))
  expect_equal(sat_status(sat_solve(read_dimacs(path))), "sat")
})

test_that("an empty file is an empty formula", {
  path <- write_lines_to_temp("c just a comment", "p cnf 0 0")
  expect_equal(read_dimacs(path), list())
})

test_that("a genuine empty clause is preserved", {
  # "0" on its own is the empty clause, which is unsatisfiable
  path <- write_lines_to_temp("p cnf 1 1", "0")
  expect_equal(read_dimacs(path), list(integer()))
  expect_equal(sat_status(sat_solve(read_dimacs(path))), "unsat")
})

test_that("malformed input is rejected with the offending token", {
  path <- write_lines_to_temp("p cnf 2 1", "1 banana 0")
  expect_error(read_dimacs(path), "banana")

  fractional <- write_lines_to_temp("p cnf 2 1", "1 2.5 0")
  expect_error(read_dimacs(fractional), "unexpected token '2.5'")
})

test_that("a missing file is an error, not an empty formula", {
  expect_error(read_dimacs(tempfile()), "no such file")
})

test_that("write_dimacs validates its input", {
  expect_error(write_dimacs(c(1, 2), tempfile()), "must be a list")
  expect_error(write_dimacs(list(c(1, 0)), tempfile()), "must not contain 0")
})

test_that("a formula read from disk solves the same as one built in memory", {
  clauses <- list(c(1, 2), c(-1, 2), c(1, -2))
  path <- tempfile(fileext = ".cnf")
  write_dimacs(clauses, path)

  expect_equal(
    sat_status(sat_solve(clauses)),
    sat_status(sat_solve(read_dimacs(path)))
  )
})

test_that("a NUL byte is refused, not read as the end of a line", {
  # readLines() ended the line at the NUL, so "1 <NUL> 0" lost its 0 and the
  # file read as the one clause (1 -1): satisfiable, where the same bytes
  # without the NUL are unsat.
  in_clause <- c(charToRaw("p cnf 1 2\n1 "), as.raw(0), charToRaw(" 0\n-1 0\n"))
  expect_error(
    read_dimacs(write_bytes_to_temp(in_clause)),
    "NUL byte at byte 13",
    class = "zusmt_dimacs_nul"
  )

  in_comment <- c(charToRaw("c a"), as.raw(0), charToRaw("b\np cnf 1 1\n1 0\n"))
  expect_error(
    read_dimacs(write_bytes_to_temp(in_comment)),
    class = "zusmt_dimacs_nul"
  )

  # The control: the same bytes without the NUL read, and are unsat.
  clean <- in_clause[in_clause != as.raw(0)]
  expect_equal(read_dimacs(write_bytes_to_temp(clean)), list(1L, -1L))
})

test_that("an intact compressed file reads as its plain twin", {
  text <- chain_cnf(2000L)
  plain <- read_dimacs(write_bytes_to_temp(charToRaw(text)))
  expect_length(plain, 2000L)

  for (type in dimacs_compressions()) {
    expect_identical(
      read_dimacs(compress_to_temp(text, type)),
      plain,
      info = type
    )
  }
})

test_that("a truncated compressed stream is refused, not read in part", {
  # Cut to half its bytes, a gzipped 5,000-clause file read with no error as
  # 2,323 clauses, the last of them cut from "2323 -2324" to "2323 -2".
  text <- chain_cnf(5000L)

  for (type in dimacs_compressions()) {
    bytes <- file_bytes(compress_to_temp(text, type))
    n <- length(bytes)
    # Half way, inside the last few bytes (gzip's length and CRC, xz's
    # footer), and the last byte alone.
    for (keep in unique(c(n %/% 2L, n - 4L, n - 1L))) {
      path <- write_bytes_to_temp(bytes[seq_len(keep)])
      expect_error(
        read_dimacs(path),
        "is not a complete",
        class = "zusmt_dimacs_corrupt",
        info = sprintf("%s cut to %d of %d bytes", type, keep, n)
      )
    }
  }
})

test_that("a corrupted compressed stream is refused", {
  text <- chain_cnf(2000L)

  for (type in setdiff(dimacs_compressions(), "zstd")) {
    bytes <- file_bytes(compress_to_temp(text, type))
    at <- length(bytes) %/% 2L
    bytes[at] <- xor(bytes[at], as.raw(0x10))
    expect_error(
      read_dimacs(write_bytes_to_temp(bytes)),
      class = "zusmt_dimacs_corrupt",
      info = type
    )
  }
})

test_that("a gzip stream damaged so that it never ends is refused", {
  # fixtures/never-ends.cnf.gz is a gzipped 5,000-clause chain with one bit
  # flipped in its last block. The gzip connection then never reaches the
  # end of the stream, so it never checks the CRC, and decodes the right
  # number of bytes with no warning: the trailer's length matches too. Only
  # the CRC tells.
  path <- test_path("fixtures", "never-ends.cnf.gz")
  expect_error(
    read_dimacs(path),
    "length or CRC",
    class = "zusmt_dimacs_corrupt"
  )
})

test_that("a gzip trailer must record the CRC and length of what was read", {
  text <- chain_cnf(200L)
  bytes <- file_bytes(compress_to_temp(text, "gzip"))
  out <- charToRaw(text)
  n <- length(bytes)
  expect_true(gzip_trailer_matches(bytes, out))

  crc <- bytes
  crc[n - 7L] <- xor(crc[n - 7L], as.raw(1))
  expect_false(gzip_trailer_matches(crc, out))

  # A trailer claiming 4 GiB: memDecompress() would size its buffer from it.
  huge <- bytes
  huge[(n - 3L):n] <- as.raw(0xff)
  expect_false(gzip_trailer_matches(huge, out))
  expect_error(
    read_dimacs(write_bytes_to_temp(huge)),
    class = "zusmt_dimacs_corrupt"
  )

  expect_false(gzip_trailer_matches(bytes[1:10], raw()))
})

test_that("bytes after a gzip or bzip2 stream are refused, not dropped", {
  # memDecompress() stops at the end of the first bzip2 stream, and the
  # connections skip bytes after the last member; either way something
  # would be lost without a word.
  one <- chain_cnf(200L)
  for (type in c("gzip", "bzip2")) {
    bytes <- file_bytes(compress_to_temp(one, type))

    concatenated <- write_bytes_to_temp(c(bytes, bytes))
    expect_error(
      read_dimacs(concatenated),
      class = "zusmt_dimacs_corrupt",
      info = paste(type, "twice")
    )

    trailing <- write_bytes_to_temp(c(bytes, charToRaw("1 2 0\n")))
    expect_error(
      read_dimacs(trailing),
      class = "zusmt_dimacs_corrupt",
      info = paste(type, "and trailing text")
    )
  }
})

test_that("every read_dimacs() error is a zusmt_dimacs_error", {
  bad_token <- write_lines_to_temp("p cnf 2 1", "1 banana 0")
  expect_error(read_dimacs(bad_token), class = "zusmt_dimacs_bad_token")

  too_big <- write_lines_to_temp(sprintf("1 %d 0", max_var() + 1L))
  expect_error(read_dimacs(too_big), class = "zusmt_dimacs_literal_range")

  expect_error(read_dimacs(tempfile()), class = "zusmt_dimacs_missing")

  for (path in list(bad_token, too_big, tempfile())) {
    expect_error(read_dimacs(path), class = "zusmt_dimacs_error")
    expect_error(read_dimacs(path), class = "zusmt_error")
  }
})

test_that("the same bytes read the same way in every locale", {
  utf8 <- utf8_ctype()
  skip_if(is.na(utf8), "no UTF-8 locale to compare with C")

  body <- charToRaw("p cnf 2 1\n1 -2 0\n")
  formula <- list(c(1L, -2L))
  # Comments are bytes, in whatever encoding their author used. A latin1 one
  # was refused under UTF-8 ("unexpected token 'NA'", with warnings) and read
  # under C; a UTF-8 BOM was read under UTF-8 and refused under C.
  readable <- list(
    latin1_comment = c(
      charToRaw("c Jos"),
      as.raw(0xe9),
      charToRaw(" was here\n"),
      body
    ),
    utf8_comment = c(
      charToRaw("c Jos"),
      as.raw(c(0xc3, 0xa9)),
      charToRaw("\n"),
      body
    ),
    bom = c(as.raw(c(0xef, 0xbb, 0xbf)), body),
    bom_before_comment = c(
      as.raw(c(0xef, 0xbb, 0xbf)),
      charToRaw("c x\n"),
      body
    )
  )
  for (case in names(readable)) {
    path <- write_bytes_to_temp(readable[[case]])
    expect_identical(
      read_dimacs_in(path, "C"),
      formula,
      info = paste(case, "C")
    )
    expect_identical(
      read_dimacs_in(path, utf8),
      formula,
      info = paste(case, utf8)
    )
  }

  # Outside a comment, a non-ASCII byte is never whitespace or a digit, in
  # any locale: a no-break space, a latin1 one, a fullwidth digit, and a BOM
  # anywhere but the start.
  refused <- list(
    utf8_nbsp = c(charToRaw("1"), as.raw(c(0xc2, 0xa0)), charToRaw("-2 0\n")),
    latin1_nbsp = c(charToRaw("1"), as.raw(0xa0), charToRaw("-2 0\n")),
    fullwidth_one = c(as.raw(c(0xef, 0xbc, 0x91)), charToRaw(" 0\n")),
    inner_bom = c(body, as.raw(c(0xef, 0xbb, 0xbf)), charToRaw("2 0\n"))
  )
  for (case in names(refused)) {
    path <- write_bytes_to_temp(refused[[case]])
    in_c <- read_dimacs_in(path, "C")
    expect_identical(read_dimacs_in(path, utf8), in_c, info = case)
    expect_true("zusmt_dimacs_bad_token" %in% in_c, info = case)
  }
})

test_that("a bad token is shown escaped, whatever its bytes", {
  path <- write_bytes_to_temp(c(
    charToRaw("1 x"),
    as.raw(0xe9),
    charToRaw(" 0\n")
  ))
  expect_error(
    read_dimacs(path),
    "unexpected token 'x\\\\xe9'",
    class = "zusmt_dimacs_bad_token"
  )

  long <- write_lines_to_temp(paste0("1 ", strrep("z", 500), " 0"))
  err <- tryCatch(read_dimacs(long), error = identity)
  expect_lt(nchar(conditionMessage(err)), 150L)
})

test_that("write_dimacs() writes the same bytes in every locale, and they read back", {
  utf8 <- utf8_ctype()
  skip_if(is.na(utf8), "no UTF-8 locale to compare with C")

  clauses <- list(c(1L, -2L), 3L)
  latin1 <- "Jos\xe9"
  Encoding(latin1) <- "latin1"
  comment <- c("caf\u00e9", latin1, "two\nlines")
  write_in <- function(ctype) {
    withr::local_locale(c(LC_CTYPE = ctype))
    path <- tempfile(fileext = ".cnf")
    write_dimacs(clauses, path, comment = comment)
    file_bytes(path)
  }

  bytes <- write_in("C")
  expect_identical(write_in(utf8), bytes)
  # UTF-8, and LF line ends on every platform.
  expected <- "c caf\u00e9\nc Jos\u00e9\nc two\nc lines\np cnf 3 2\n1 -2 0\n3 0\n"
  expect_identical(bytes, charToRaw(enc2utf8(expected)))

  path <- write_bytes_to_temp(bytes)
  expect_identical(read_dimacs_in(path, "C"), clauses)
  expect_identical(read_dimacs_in(path, utf8), clauses)
})

test_that("CRLF and lone CR line ends read as LF ones do", {
  # readLines() ended a line at each; a comment must still end at a CR.
  formula <- list(c(1L, -2L), 3L)
  for (eol in c("\n", "\r\n", "\r")) {
    text <- paste0("c x", eol, "p cnf 3 2", eol, "1 -2 0", eol, "3 0", eol)
    path <- write_bytes_to_temp(charToRaw(text))
    expect_identical(read_dimacs(path), formula, info = encodeString(eol))
  }
})
