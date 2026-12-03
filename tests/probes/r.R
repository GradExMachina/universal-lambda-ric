args <- commandArgs(trailingOnly=TRUE)
total <- function(s) {
  ops <- jsonlite::fromJSON(s, simplifyVector=FALSE)$InitialExecutionState$Operations
  length(ops)+sum(vapply(ops,function(op)
    if (is.null(op$StepDetails)) 0 else nchar(op$StepDetails$Result,type="bytes"),numeric(1)))
}
if (Sys.getenv("BENCH_UPSTREAM")=="1") {
  library(lambdr)
  cfg <- lambda_config(handler=identity,serialiser=as.character)
  for(i in seq_len(as.integer(args[2]))) {
    event <- lambdr:::wait_for_event(cfg)
    event$result <- as.integer(total(event$event_content))
    attr(event,"result_calculated") <- TRUE
    stopifnot(httr::status_code(lambdr:::post_result(event,cfg))==202)
  }
  quit()
}
source("bindings/r/ric.R")
client <- ric_client()
test <- Sys.getenv("SNAP_TEST")
if (test!="") {
  client$snapstart(function(){
    cat("before\n")
    if (test=="before") stop("before")
  }, function(seed) {
    stopifnot(length(seed)==32)
    cat("after",as.character(seed[1:8]),"\n")
    if (test=="after") stop("after")
  })
  cat("ready\n")
} else if (length(args)>0 && args[1]=="binary") {
  chunks <- as.integer(args[3])
  for (i in seq_len(as.integer(args[2]))) {
    e <- client$poll()
    if (chunks==0) client$post(e,e$body,e$type) else {
      s <- client$stream(e,e$type)
      for (j in seq_len(chunks)) s$write(e$body)
      s$finish()
    }
  }
} else if (length(args)>0) {
  for(i in seq_len(as.integer(args[2]))) {
    e <- client$poll()
    client$post(e,as.character(as.integer(total(rawToChar(e$body)))))
  }
} else {
  client$lifecycle(FALSE,"Init","{}")
  client$restore()
  client$lifecycle(TRUE,"Restore","{}")
  ack <- file("stdin","rb")
  for(i in 1:4){
    e <- client$poll()
    stopifnot(e$deadline=="1900000000000",e$tenant=="tenant",e$trace=="trace-123",
              e$arn=="arn:example",e$context=="context",e$identity=="identity")
    if (i==1) client$post(e,e$body,e$type)
    if (i==2) client$post(e,"{}",kind="Handler",trace="trace")
    if (i>2) {
      s <- client$stream(e,e$type)
      s$write("first")
      stopifnot(identical(readBin(ack,"raw",1),charToRaw("y")))
      if(i==3) {
        s$write(raw())
        for(j in 1:4) s$write(e$body)
        s$finish()
      } else s$finish("Midstream","{}")
    }
  }
  close(ack)
}
client$close()
