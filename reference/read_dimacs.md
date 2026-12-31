# Read a formula from a DIMACS CNF file

DIMACS is the format every SAT solver and benchmark set speaks, so this
is usually how a real problem arrives.

## Usage

``` r
read_dimacs(path)
```

## Arguments

- path:

  Path to a `.cnf` file, which may be compressed.

## Value

A list of integer vectors, one per clause, suitable for
[`sat_solve()`](https://pedrobtz.github.io/zusmt/reference/sat_solve.md)
or
[`sat_solver()`](https://pedrobtz.github.io/zusmt/reference/sat_solver.md).

## Details

The parser is deliberately lenient about the things files in the wild
actually do:

- clauses may span several lines, and several clauses may share one;

- the `p cnf` header is not required, and its counts are not trusted –
  plenty of files disagree with themselves, and the clauses are the
  truth;

- a final clause missing its terminating `0` is still read;

- a `%` line ends the file, which is what SATLIB benchmarks use. Without
  this the `0` that follows it would be read as an empty clause and turn
  every SATLIB instance unsatisfiable.

It is strict about what can only be corruption. A file compressed with
gzip, bzip2, xz or zstd (where R supports zstd) is decompressed, and
must decode completely: a truncated or damaged stream is an error, not
the clauses before the damage. So is a gzip or bzip2 file with anything
after its first stream, such as a second one appended to it (decompress
those first). A NUL byte anywhere is an error too.

The file is read as bytes, so the result does not depend on the
session's locale. Comments may be in any encoding, since they are
skipped unread; outside them, only ASCII whitespace separates tokens. A
UTF-8 byte order mark at the start of the file is skipped.

Every error `read_dimacs()` raises has class `zusmt_dimacs_error`, under
`zusmt_error`, and one of `zusmt_dimacs_missing` (no such file),
`zusmt_dimacs_corrupt` (a compressed stream that does not decode),
`zusmt_dimacs_nul`, `zusmt_dimacs_bad_token` (anything but a decimal
integer outside comments) or `zusmt_dimacs_literal_range` (a literal
beyond the maximum variable index).

## See also

[`write_dimacs()`](https://pedrobtz.github.io/zusmt/reference/write_dimacs.md)

## Examples

``` r
f <- tempfile(fileext = ".cnf")
write_dimacs(list(c(1, 2), c(-1, 3)), f)
read_dimacs(f)
#> [[1]]
#> [1] 1 2
#> 
#> [[2]]
#> [1] -1  3
#> 
sat_solve(read_dimacs(f))
#> <zusmt_sat_solution> sat  (3 variables, 2 active clauses, 0.000s)
#>  variable value
#>         1  TRUE
#>         2  TRUE
#>         3  TRUE
```
