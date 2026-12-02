# Preflight de scoring COM; no calcula scores ni escribe en el almacen.
all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))

args <- commandArgs(trailingOnly = TRUE)
if (!length(args) %in% 1:2) {
  stop("Uso: validar_scoring_com.R <almacen_local_o_cache> [bootstrap_day]")
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "preflight_scoring_com")
bootstrap_day <- if (length(args) == 2L) args[[2L]] else NULL
result <- rf_com_scoring_preflight(store, cache, bootstrap_day)
if (!identical(result$status, "listo")) {
  cat("SCORING_COM_PREFLIGHT_BLOCKED reason=", result$reason, "\n", sep = "")
  quit(save = "no", status = 2L)
}
cat("SCORING_COM_PREFLIGHT_READY mode=", result$mode,
  " processed=", result$processed_version_id,
  " model=", result$model_version, "\n", sep = "")
