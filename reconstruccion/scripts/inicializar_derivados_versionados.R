# Incorpora una salida Parquet completa como primera version procesada.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: inicializar_derivados_versionados.R <parquet_completo> <almacen_local>")
}
source_parquet <- normalizePath(args[[1L]], winslash = "/", mustWork = TRUE)
config <- rf_config(root)
store <- rf_store(config, "archive", args[[2L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "cache_derivados_versionados")
dir.create(cache, recursive = TRUE, showWarnings = FALSE)
result <- rf_import_processed_parquet(store, source_parquet, cache)
cat("DERIVADOS_VERSIONADOS_INICIAL_OK version=", result$version_id,
  " particiones=", length(result$partitions), "\n", sep = "")
