# An LRAT checker, independent of CaDiCaL and of zusmt's renumbering (#97).
#
# It numbers the CNF's clauses 1..m in order, as write_dimacs() writes them
# and as every LRAT checker does, and checks each step hint by hint: with the
# step's literals assumed false, each hint must be unit (it then propagates)
# or falsified (a conflict, which ends the check). A hint that is satisfied,
# that leaves two literals open, or that names a clause not present fails
# the step. Step ids must increase and stay above m, and a deleted clause is
# gone. It returns TRUE only if a step derives the empty clause.
#
# Only what CaDiCaL writes is supported: no RAT steps (negative hints).
lrat_check <- function(cnf, steps) {
  m <- length(cnf)
  db <- vector("list", m)
  db[seq_len(m)] <- lapply(cnf, as.integer)
  last <- m
  refuted <- FALSE
  for (k in seq_along(steps)) {
    step <- steps[[k]]
    if (step$kind == "d") {
      for (id in step$ids) {
        if (id < 1 || id > length(db) || is.null(db[[id]])) {
          return(lrat_fail(k, sprintf("deletes clause %d, not present", id)))
        }
        db[id] <- list(NULL)
      }
      next
    }
    if (step$id <= last) {
      return(lrat_fail(
        k,
        sprintf("id %d is not above %d", step$id, last)
      ))
    }
    last <- step$id
    if (any(step$hints < 0)) {
      return(lrat_fail(k, "has a RAT hint"))
    }
    # value[v]: TRUE, FALSE or NA for variable v
    value <- logical(0)
    assign_false <- function(lits) {
      value[abs(lits)] <<- lits < 0
    }
    assign_false(step$literals)
    conflict <- FALSE
    for (h in step$hints) {
      clause <- if (h >= 1 && h <= length(db)) db[[h]] else NULL
      if (is.null(clause)) {
        return(lrat_fail(k, sprintf("hint %d is not a live clause", h)))
      }
      v <- value[abs(clause)] # NA past the end, too
      lit_true <- !is.na(v) & (v == (clause > 0))
      lit_open <- is.na(v)
      if (any(lit_true)) {
        return(lrat_fail(k, sprintf("hint %d is satisfied, not unit", h)))
      }
      if (sum(lit_open) > 1L) {
        return(lrat_fail(k, sprintf("hint %d is not unit", h)))
      }
      if (sum(lit_open) == 0L) {
        conflict <- TRUE
        break
      }
      unit <- clause[lit_open]
      value[abs(unit)] <- unit > 0
    }
    if (!conflict) {
      return(lrat_fail(k, "its hints end without a conflict"))
    }
    if (step$id > length(db)) {
      length(db) <- step$id
    }
    db[step$id] <- list(as.integer(step$literals))
    if (!length(step$literals)) {
      refuted <- TRUE
    }
  }
  if (!refuted) {
    return(structure(FALSE, reason = "no step derives the empty clause"))
  }
  TRUE
}

lrat_fail <- function(k, why) {
  structure(FALSE, reason = sprintf("step %d %s", k, why))
}

# Parses textual LRAT: "id lits 0 hints 0" and "id d ids 0".
parse_text_lrat <- function(path) {
  lines <- trimws(readLines(path))
  lines <- lines[nzchar(lines)]
  lapply(lines, function(line) {
    tokens <- strsplit(line, "[[:space:]]+")[[1]]
    if (identical(tokens[2], "d")) {
      ids <- as.numeric(tokens[-(1:2)])
      return(list(kind = "d", ids = ids[ids != 0]))
    }
    values <- as.numeric(tokens[-1])
    zeros <- which(values == 0)
    list(
      kind = "a",
      id = as.numeric(tokens[1]),
      literals = values[seq_len(zeros[1] - 1L)],
      hints = values[seq.int(
        zeros[1] + 1L,
        length.out = zeros[2] - zeros[1] - 1L
      )]
    )
  })
}

# Parses binary LRAT: 'a' id lits 0 hints 0, and 'd' ids 0. Every number is
# variable-byte, and an id i, like a literal, is written as 2|i| + (i < 0).
parse_binary_lrat <- function(path) {
  bytes <- as.integer(readBin(path, "raw", file.size(path)))
  i <- 1L
  number <- function() {
    x <- 0
    shift <- 0
    repeat {
      if (i > length(bytes)) {
        stop("truncated binary LRAT")
      }
      b <- bytes[i]
      i <<- i + 1L
      x <- x + bitwAnd(b, 0x7f) * 2^shift
      shift <- shift + 7
      if (bitwAnd(b, 0x80) == 0L) break
    }
    if (x %% 2 == 1) -(x %/% 2) else x %/% 2
  }
  until_zero <- function() {
    out <- numeric()
    repeat {
      x <- number()
      if (x == 0) {
        break
      }
      out <- c(out, x)
    }
    out
  }
  steps <- list()
  while (i <= length(bytes)) {
    kind <- bytes[i]
    i <- i + 1L
    if (kind == 0x64) {
      steps[[length(steps) + 1L]] <- list(kind = "d", ids = until_zero())
    } else if (kind == 0x61) {
      id <- number()
      literals <- until_zero()
      hints <- until_zero()
      steps[[length(steps) + 1L]] <- list(
        kind = "a",
        id = id,
        literals = literals,
        hints = hints
      )
    } else {
      stop(sprintf("byte %d: not a step marker", i - 1L))
    }
  }
  steps
}

# lrat-check from the drat-trim repository, when it is on the PATH.
lrat_check_binary <- function() {
  found <- Sys.which("lrat-check")
  if (nzchar(found)) found else NULL
}

# Traces an LRAT proof of `clauses`, added in `batches` (a list of clause
# lists, with a solve after each), and returns the CNF in the order added
# together with the proof's path and the last status.
trace_lrat <- function(batches, binary = FALSE, assumptions = integer()) {
  path <- tempfile(fileext = ".lrat")
  s <- sat_solver()
  sat_trace_proof(s, path, format = "lrat", binary = binary)
  status <- NA_character_
  for (b in batches) {
    sat_add(s, b)
    status <- sat_status(sat_solve(s, assumptions = assumptions))
  }
  sat_close_proof(s)
  list(cnf = unlist(batches, recursive = FALSE), path = path, status = status)
}

# A proof at `path` checks against `cnf`, by lrat_check() and by lrat-check
# when it is on the PATH.
expect_lrat_verified <- function(cnf, path, binary = FALSE) {
  steps <- if (binary) parse_binary_lrat(path) else parse_text_lrat(path)
  verdict <- lrat_check(cnf, steps)
  expect_true(verdict, label = attr(verdict, "reason", exact = TRUE))
  checker <- lrat_check_binary()
  if (!is.null(checker) && !binary) {
    cnf_path <- tempfile(fileext = ".cnf")
    write_dimacs(cnf, cnf_path)
    out <- suppressWarnings(system2(
      checker,
      c(cnf_path, path),
      stdout = TRUE,
      stderr = TRUE
    ))
    expect_true(any(trimws(out) == "c VERIFIED"), label = "lrat-check")
  }
}
