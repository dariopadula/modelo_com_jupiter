# Registra territorio y feriados requeridos por el scoring ZL.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R")); rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R")); rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 5L) {
  stop(paste("Uso: registrar_referencias_zl_iniciales.R <segmentos.parquet>",
    "<feriados.R> <almacen> <cluster_version> <source_reference>"))
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[3L]])
result <- rf_register_initial_zl_references(store, args[[1L]], args[[2L]],
  args[[4L]], args[[5L]], file.path(config$values[["RF_RUNTIME_PATH"]],
    "registro_referencias_zl"))
cat("REFERENCIAS_ZL_INICIALES_OK version=", result$reference_version,
  " cluster=", result$cluster_version, " clusters=", result$clusters,
  " feriados=", result$holidays, "\n", sep = "")
