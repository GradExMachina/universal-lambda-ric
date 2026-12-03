handler <- function(value, context) {
  if (value == "fail") stop("fixture failure")
  list(id=context$aws_request_id, n=nchar(value))
}

before_snapshot <- function() paused <<- TRUE
after_restore <- function(seed) stopifnot(paused, length(seed) == 32L)
