# Materializa una entrega fuentes_v2 y la archiva sin reconciliar crudos ni derivados.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 3L) {
  stop("Uso: archivar_entrega.R <manifest_key> <raiz_local_entrega> <raiz_local_almacen>")
}

config <- rf_config(root)
input_store <- rf_store(config, "input", args[[2L]])
archive_store <- rf_store(config, "archive", args[[3L]])
manifest_key <- args[[1L]]
if (input_store$backend == "cloudera_s3") {
  manifest_key <- substring(config$values[["INGESTA_S3_MANIFEST_KEY"]],
    nchar(input_store$prefix) + 2L)
}
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "cache_archivo_crudos")
delivery <- rf_materialize_delivery(input_store, manifest_key, file.path(cache, "entregas"))
result <- rf_archive_delivery(delivery, archive_store, file.path(cache, "verificacion"))

cat("T2_ARCHIVO_CRUDOS_OK: delivery=", result$delivery_id, " status=", result$status,
  " manifest=", result$manifest_key, "\n", sep = "")
