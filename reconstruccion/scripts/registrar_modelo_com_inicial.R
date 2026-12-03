# Registra y activa el primer bundle COM en un almacen sin modelo previo.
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
source(file.path(root, "R/registro/registro_modelo_com.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 4L) {
  stop(paste(
    "Uso: registrar_modelo_com_inicial.R",
    "<bundle.rds> <almacen_local> <model_version> <training_reference>"
  ))
}

config <- rf_config(root)
store <- rf_store(config, "archive", args[[2L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]],
  "registro_modelo_com")
result <- rf_register_initial_com_model(
  store = store,
  bundle_path = args[[1L]],
  model_version = args[[3L]],
  training_reference = args[[4L]],
  cache = cache
)

cat("MODELO_COM_INICIAL_OK version=", result$model_version,
  " cluster=", result$cluster_version, "\n", sep = "")
