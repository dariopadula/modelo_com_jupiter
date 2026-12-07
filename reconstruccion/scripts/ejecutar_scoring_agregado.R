# Calcula A0/P3 para un dia y activa su salida versionada.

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
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/modelos/agregado_a0_p3.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: ejecutar_scoring_agregado.R <almacen> <dia>")
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "ejecutor_agregado")
result <- rf_run_active_aggregate_scoring(store, cache, args[[2L]])
details <- if (is.null(result$segmentos)) "" else paste0(
  " segmentos=", result$segmentos, " barrios=", result$barrios)

cat("SCORING_AGREGADO_", toupper(result$status),
  " version=", result$version_id,
  " state_day=", as.character(result$state_day), details, "\n", sep = "")
