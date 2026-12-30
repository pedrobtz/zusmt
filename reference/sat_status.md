# The outcome of a solve

The outcome of a solve

## Usage

``` r
sat_status(x)

sat_is_sat(x)
```

## Arguments

- x:

  A
  [zusmt_sat_solution](https://pedrobtz.github.io/zusmt/reference/zusmt_sat_solution.md)
  or
  [zusmt_sat_solutions](https://pedrobtz.github.io/zusmt/reference/zusmt_sat_solutions.md)
  object.

## Value

`sat_status()` returns one of `"sat"`, `"unsat"` or `"unknown"`.
`sat_is_sat()` returns `TRUE` only for `"sat"`.

`"unknown"` means the solver stopped before deciding, which happens when
a resource limit was set. It is not a weaker `"unsat"`.

## Examples

``` r
sol <- sat_solve(list(c(1, 2)))
sat_status(sol)
#> [1] "sat"
sat_is_sat(sol)
#> [1] TRUE
```
