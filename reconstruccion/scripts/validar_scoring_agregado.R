# Valida A0/P3, referencias, derivados y fecha sin calcular pronosticos.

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
source(file.path(root, "R/registro/registro_modelo_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: validar_scoring_agregado.R <almacen> <dia>")
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "preflight_agregado")
result <- rf_aggregate_scoring_preflight(store, cache, args[[2L]])
if (!identical(result$status, "listo")) {
  stop("Scoring agregado bloqueado: ", result$reason)
}

cat("SCORING_AGREGADO_PREFLIGHT_READY day=", as.character(result$day),
  " processed=", result$processed$manifest$version_id,
  " model=", result$model$descriptor$model_version,
  " context_from=", as.character(result$context_from), "\n", sep = "")
