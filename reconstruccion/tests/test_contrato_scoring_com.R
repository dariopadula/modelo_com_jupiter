all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/acceso/entregas.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))

manifest <- list(
  contract_version = "fuentes_v2",
  delivery_id = "entrega_20261125",
  timezone = "America/Montevideo",
  com = list(
    complete_through = "2026-11-23",
    max_event_timestamp = "2026-11-25T23:59:00-03:00"
  ),
  levante = list(
    available_through_timestamp = "2026-11-25T01:30:00-03:00"
  )
)

ready <- rf_scoring_com_marks(manifest)
stopifnot(
  identical(ready$status, "listo"),
  is.null(ready$reason),
  inherits(ready$marks$levante_available_through, "POSIXct"),
  identical(ready$marks$com_complete_through, as.Date("2026-11-23")),
  identical(ready$marks$timezone, "America/Montevideo"),
  identical(ready$marks$cutoff_policy,
    "01:00_America/Montevideo_y_COM_D-2")
)

open <- manifest
open$com$complete_through <- NULL
blocked <- rf_scoring_com_marks(open)
stopifnot(
  identical(blocked$status, "bloqueado"),
  identical(blocked$reason, "cierre_com_no_declarado"),
  is.null(blocked$marks)
)

# El ultimo evento no reemplaza un cierre ausente.
open$com$max_event_timestamp <- "2027-01-01T00:00:00-03:00"
stopifnot(identical(rf_scoring_com_marks(open)$status, "bloqueado"))

bad <- manifest
bad$timezone <- "UTC"
stopifnot(inherits(try(rf_scoring_com_marks(bad), silent = TRUE), "try-error"))
bad <- manifest
bad$levante$available_through_timestamp <- "2026-11-25"
stopifnot(inherits(try(rf_scoring_com_marks(bad), silent = TRUE), "try-error"))
bad <- manifest
bad$com$complete_through <- "sin_fecha"
stopifnot(inherits(try(rf_scoring_com_marks(bad), silent = TRUE), "try-error"))

cat("SCORING_COM_CONTRATO_OK\n")
