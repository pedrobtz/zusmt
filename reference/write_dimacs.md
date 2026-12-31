# Write a formula to a DIMACS CNF file

The file is the same bytes in every locale and on every platform:
comments are written in UTF-8, and lines end in a line feed.

## Usage

``` r
write_dimacs(x, path, comment = NULL)
```

## Arguments

- x:

  A list of clauses, as accepted by
  [`sat_add()`](https://pedrobtz.github.io/zusmt/reference/sat_add.md).

- path:

  Path to write to.

- comment:

  Optional character vector written as `c` comment lines at the top of
  the file. An element containing line breaks becomes several comment
  lines, so a comment can never be read back as formula.

## Value

`path`, invisibly.

## See also

[`read_dimacs()`](https://pedrobtz.github.io/zusmt/reference/read_dimacs.md)

## Examples

``` r
f <- tempfile(fileext = ".cnf")
write_dimacs(list(c(1, 2), c(-1, 3)), f, comment = "an example")
cat(readLines(f), sep = "\n")
#> c an example
#> p cnf 3 2
#> 1 2 0
#> -1 3 0
```
