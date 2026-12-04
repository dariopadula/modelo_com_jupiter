# Puntua un dia ZL y activa la salida versionada.
all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_modelo_zl.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/features/zl_receta.R"))
source(file.path(root, "R/modelos/zl_xgboost.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: ejecutar_scoring_zl.R <almacen> <dia>")
}

config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "ejecutor_zl")
result <- rf_run_active_zl_scoring(store, cache, args[[2L]])
prediction_text <- if (is.null(result$predictions)) {
  ""
} else {
  paste0(" predictions=", result$predictions)
}

cat(
  "SCORING_ZL_", toupper(result$status),
  " version=", result$version_id,
  " state_day=", as.character(result$state_day),
  prediction_text,
  "\n",
  sep = ""
)
