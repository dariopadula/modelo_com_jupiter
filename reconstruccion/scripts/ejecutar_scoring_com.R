# Continua el scoring COM activo hasta un dia explicito y activa el resultado.
all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "R/modelos/com_logistico.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_incremental_com.R"))
source(file.path(root, "R/operacion/ejecutor_scoring_com.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: ejecutar_scoring_com.R <almacen_local_o_cache> <through_day>")
}

config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]],
  "ejecutor_scoring_com")
result <- rf_run_active_com_scoring(store, cache, args[[2L]])

cat("SCORING_COM_INCREMENTAL_", toupper(result$status),
  " version=", result$version_id,
  " state_day=", as.character(result$state_day), "\n", sep = "")
