all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/entregas.R"))
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))

processed <- list(manifest = list(version_id = "procesado_v1",
  processed_through = "2026-01-10"))
checkpoint <- list(version_cluster = "v1")
raw <- list(manifest = list(delivery_id = "entrega_v1"))
coverage <- list(
  list(family = "com", complete_through = "2026-01-08",
    available_through_timestamp = "2026-01-10T02:00:00-03:00"),
  list(family = "levante", complete_through = "2026-01-09",
    available_through_timestamp = "2026-01-10T02:00:00-03:00")
)
archive <- list(archive_contract_version = "crudos_v1",
  delivery_id = "entrega_v1", timezone = "America/Montevideo",
  coverage = coverage)
descriptor <- list(model_id = "com_reclamo", model_version = "com_v1",
  cluster_version = "v1")
active <- list(descriptor = descriptor)

blocked <- rf_com_scoring_preflight_plan(processed, checkpoint, raw, archive,
  active)
stopifnot(identical(blocked$status, "bloqueado"),
  identical(blocked$reason, "bootstrap_day_requerido"))
ready <- rf_com_scoring_preflight_plan(processed, checkpoint, raw, archive,
  active, bootstrap_day = as.Date("2026-01-10"))
stopifnot(identical(ready$status, "listo"),
  identical(ready$mode, "bootstrap"), ready$bootstrap_day == as.Date("2026-01-10"))

scoring <- list(manifest = list(version_id = "scoring_v1", model_version = "com_v1",
  cluster_version = "v1", state_day = "2026-01-09"))
incremental <- rf_com_scoring_preflight_plan(processed, checkpoint, raw,
  archive, active, scoring)
stopifnot(identical(incremental$status, "listo"),
  identical(incremental$mode, "incremental"),
  identical(incremental$scoring_version_id, "scoring_v1"))

open_archive <- archive
open_archive$coverage[[1L]]$complete_through <- NULL
open <- rf_com_scoring_preflight_plan(processed, checkpoint, raw, open_archive,
  active, bootstrap_day = as.Date("2026-01-10"))
stopifnot(identical(open$status, "bloqueado"),
  identical(open$reason, "cierre_com_no_declarado"))

bad_checkpoint <- checkpoint
bad_checkpoint$version_cluster <- "otra"
stopifnot(inherits(try(rf_com_scoring_preflight_plan(processed,
  bad_checkpoint, raw, archive, active, bootstrap_day = as.Date("2026-01-10")),
  silent = TRUE), "try-error"))

cat("SCORING_COM_PREFLIGHT_OK\n")
