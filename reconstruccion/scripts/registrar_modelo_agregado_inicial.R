# Registra el bundle A0/P3 de referencia; no entrena ni puntua.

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
source(file.path(root, "R/registro/registro_modelo_zl.R"))
source(file.path(root, "R/registro/registro_modelo_agregado.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 4L) {
  stop(paste("Uso: registrar_modelo_agregado_inicial.R",
    "<almacen> <bundle.rds> <version> <referencia>"))
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "registro_agregado")
result <- rf_register_initial_aggregate_model(store, args[[2L]], args[[3L]],
  args[[4L]], cache)

cat("MODELO_AGREGADO_INICIAL_OK version=", result$model_version,
  " cluster=", result$cluster_version, "\n", sep = "")
