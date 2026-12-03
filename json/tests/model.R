source("json/generated/model.R")
event <- ric_LambdaEvent(jsonlite::fromJSON("json/tests/event.json", simplifyVector = FALSE))
stopifnot(inherits(event$context, "ric_Context"),
          event$context$identity$identityPoolId == "pool",
          event$context$deadline == 1900000000000,
          is.null(event$context$xray_trace_id),
          identical(unlist(event$payload), 1:3))
