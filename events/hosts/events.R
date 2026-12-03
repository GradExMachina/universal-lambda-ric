check_event <- function(model, payload) {
  stopifnot(is.character(model), length(model) == 1, !is.na(model), is.raw(payload))
  if (!is.loaded("ric_check_r")) dyn.load("dist/events/check_r.so")
  .Call("ric_check_r", charToRaw(model), payload)
}
