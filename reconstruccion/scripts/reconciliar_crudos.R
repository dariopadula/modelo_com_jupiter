# Reconcilia una entrega ya archivada y activa una version canonica de crudos.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: reconciliar_crudos.R <delivery_id> <raiz_local_almacen>")
}

config <- rf_config(root)
store <- rf_store(config, "archive", args[[2L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "cache_reconciliacion_crudos")
result <- rf_reconcile_raw_delivery(store, args[[1L]], cache)

cat("T2_RECONCILIACION_CRUDOS_OK: delivery=", args[[1L]], " status=", result$status,
  " version=", result$version_id, "\n", sep = "")
