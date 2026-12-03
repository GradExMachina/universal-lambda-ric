ric_client <- function(addr=Sys.getenv("AWS_LAMBDA_RUNTIME_API"), dll="dist/ric_r.so") {
  if (!is.loaded("ur_open")) dyn.load(dll)
  s <- .Call("ur_open", addr)
  bytes <- function(x) if (is.raw(x)) x else charToRaw(x)
  lifecycle <- function(restore, kind, body) invisible(.Call("ur_lifecycle", s, restore, kind, bytes(body)))
  restore <- function() invisible(.Call("ur_restore", s))
  list(
    close=function() invisible(.Call("ur_close", s)),
    poll=function() {
      e <- .Call("ur_poll", s)
      names(e) <- c("body","deadline","id","trace","arn","context","identity","tenant","type","inv")
      e
    },
    post=function(e, body, type="application/json", kind=NULL, trace="")
      invisible(.Call("ur_post", s, e$id, e$inv, bytes(body), type, kind, trace)),
    lifecycle=lifecycle, restore=restore,
    snapstart=function(before, after) {
      if (Sys.getenv("AWS_LAMBDA_INITIALIZATION_TYPE") != "snap-start") return(invisible(NULL))
      tryCatch(before(), error=function(err){
        lifecycle(FALSE,"Runtime.BeforeSnapshotError",'{"errorMessage":"Before snapshot failed"}')
        stop(err)
      })
      restore()
      tryCatch({
        rng <- file("/dev/urandom","rb",raw=TRUE)
        seed <- tryCatch(readBin(rng,"raw",32), finally=close(rng))
        stopifnot(length(seed)==32)
        after(seed)
      }, error=function(err){
        lifecycle(TRUE,"Runtime.AfterRestoreError",'{"errorMessage":"After restore failed"}')
        stop(err)
      })
    },
    stream=function(e, type) {
      p <- .Call("ur_stream", s, e$id, type, e$inv)
      list(write=function(b) invisible(.Call("ur_write", p, bytes(b))),
           finish=function(kind=NULL, body=raw()) invisible(.Call("ur_finish",p,kind,bytes(body))),
           abort=function() invisible(.Call("ur_close", p)))
    }
  )
}
