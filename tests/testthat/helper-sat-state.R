# The package declares no test dependency beyond testthat, so tests restore
# the state they change with these rather than with withr.

# Evaluate `code` with the random stream seeded by `seed`, then put the
# caller's stream back as it was.
with_test_seed <- function(seed, code) {
  env <- globalenv()
  had <- exists(".Random.seed", envir = env, inherits = FALSE)
  old <- if (had) get(".Random.seed", envir = env)
  on.exit(
    if (had) {
      assign(".Random.seed", old, envir = env)
    } else if (exists(".Random.seed", envir = env, inherits = FALSE)) {
      rm(".Random.seed", envir = env)
    }
  )
  set.seed(seed)
  code
}
