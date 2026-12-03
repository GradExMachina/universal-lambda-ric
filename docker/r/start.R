source("/opt/ric/ric.R")
error_json <- function(err) jsonlite::toJSON(list(errorMessage=conditionMessage(err),
                                                  errorType="R.Error"), auto_unbox=TRUE)
client <- ric_client(dll="/opt/ric/ric_r.so")
app <- new.env()
config <- tryCatch({
  args <- strsplit(commandArgs(TRUE)[1], "::", fixed=TRUE)[[1]]
  stopifnot(length(args)==2)
  source(args[1], local=app)
  Sys.setenv("_HANDLER"=args[2])
  lambdr::lambda_config(task_root=getwd(), environ=app)
}, error=function(err) {
  client$lifecycle(FALSE, "R.InitError", error_json(err))
  stop(err)
})
if (is.function(app$before_snapshot) || is.function(app$after_restore))
  client$snapstart(app$before_snapshot, app$after_restore)
repeat {
  e <- client$poll()
  Sys.setenv("_X_AMZN_TRACE_ID"=e$trace)
  response <- tryCatch({
    text <- rawToChar(e$body)
    Encoding(text) <- "UTF-8"
    headers <- setNames(e[-1], c("lambda-runtime-deadline-ms", "lambda-runtime-aws-request-id",
        "lambda-runtime-trace-id", "lambda-runtime-invoked-function-arn",
        "lambda-runtime-client-context", "lambda-runtime-cognito-identity",
        "lambda-runtime-aws-tenant-id", "content-type", "lambda-runtime-invocation-id"))
    event <- structure(list(request_id=e$id, status_code=200, event_headers=Filter(nzchar, headers),
                            event_content=text),
                       class=lambdr:::classify_event(text), result_calculated=FALSE)
    result <- lambdr:::generate_result(event, config)
    as.character(lambdr:::serialise_result(result, config))
  }, error=identity)
  if (inherits(response, "error")) client$post(e, error_json(response), kind="R.Error")
  else client$post(e, response)
}
