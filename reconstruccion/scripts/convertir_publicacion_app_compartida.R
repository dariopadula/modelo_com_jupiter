# Convierte una publicacion app legacy al almacen de objetos compartidos.
# No recalcula datos, no activa current.json y no escribe en S3.

arguments <- commandArgs(trailingOnly = TRUE)
if (!length(arguments) %in% 2:3) {
  stop(paste(
    "Uso: convertir_publicacion_app_compartida.R",
    "<publicacion_legacy> <almacen_nuevo> [publication_id]"
  ))
}

script_arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "",
  grep("^--file=", script_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

source_path <- normalizePath(arguments[[1L]], winslash = "/", mustWork = TRUE)
destination <- arguments[[2L]]
dir.create(destination, recursive = TRUE, showWarnings = FALSE)
destination <- normalizePath(destination, winslash = "/", mustWork = TRUE)

source_manifest <- readRDS(file.path(source_path, "publicacion.rds"))
publication_id <- if (length(arguments) == 3L) {
  arguments[[3L]]
} else {
  source_manifest$publication_id
}

store <- list(backend = "local", root = destination)
result <- rf_publish_shared_app_version(source_path, store, publication_id)

cat(
  "APP_SHARED_CONVERSION_OK status=", result$status,
  " publication_id=", result$publication_id,
  " objects_new=", result$objects_new,
  " objects_reused=", result$objects_reused,
  " bytes_new=", format(result$bytes_new, scientific = FALSE),
  " manifest_bytes=", format(result$manifest_bytes, scientific = FALSE),
  " activated=false\n",
  sep = ""
)
