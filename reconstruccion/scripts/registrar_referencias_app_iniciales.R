# Registra maestro y mapa de la app vigente como referencias versionadas.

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
source(file.path(root, "R/registro/registro_referencias_app.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 4L) {
  stop(paste("Uso: registrar_referencias_app_iniciales.R",
    "<almacen> <paquete_r08.rds> <barrios.gpkg> <referencia>"))
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "registro_ref_app")
result <- rf_register_initial_app_references(store, args[[2L]], args[[3L]],
  args[[4L]], cache)

cat("REFERENCIAS_APP_INICIALES_OK version=", result$reference_version,
  " cluster=", result$cluster_version, " clusters=", result$clusters,
  "\n", sep = "")
