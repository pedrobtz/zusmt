# Get or set a CaDiCaL option

CaDiCaL exposes several hundred integer-valued tuning options, for
example `"elim"`, `"vivify"` or `"restartint"`. Names are CaDiCaL's own;
an unknown name is an error rather than a silent no-op.

## Usage

``` r
sat_option(solver, name, value)
```

## Arguments

- solver:

  A `zusmt_sat_solver`.

- name:

  A single option name.

- value:

  A whole number to set, within the option's range. When missing, the
  current value is returned instead.

## Value

The option value as an integer; when setting, the value now stored,
invisibly.

## Details

Each option has a range, and a value outside it is an error. CaDiCaL
itself would clamp it to the nearest bound without saying so.

Three options cannot be set, and setting one is an error of class
`zusmt_sat_unsupported_option`: `"factor"`, `"factorcheck"` and
`"checkfrozen"`. `"factor"` has CaDiCaL add variables of its own, which
[`sat_n_vars()`](https://pedrobtz.github.io/zusmt/reference/sat_n_vars.md)
would count as yours and which no later clause may use, and it and the
other two make CaDiCaL refuse literals that zusmt accepts, which leaves
the solver unusable. Reading them is allowed.

## Examples

``` r
s <- sat_solver()
sat_option(s, "elim")
#> [1] 1
sat_option(s, "elim", 0)
```
