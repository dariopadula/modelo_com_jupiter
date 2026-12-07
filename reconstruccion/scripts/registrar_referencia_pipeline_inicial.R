# Registra la referencia de miembros de clusters usada por la actualizacion.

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
source(file.path(root, "R/registro/registro_referencia_pipeline.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 3L) {
  stop("Uso: registrar_referencia_pipeline_inicial.R <almacen> <miembros.parquet> <referencia>")
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "registro_ref_pipeline")
result <- rf_register_initial_pipeline_reference(store, args[[2L]], args[[3L]],
  cache)

cat("REFERENCIA_PIPELINE_INICIAL_OK version=", result$reference_version,
  " cluster=", result$cluster_version, " rows=", result$rows, "\n", sep = "")
