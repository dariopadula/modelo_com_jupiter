# Registra barrio, segmento y feriados requeridos por A0/P3.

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
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 6L) {
  stop(paste("Uso: registrar_referencias_agregado_iniciales.R",
    "<almacen> <admin.parquet> <segmento.parquet> <feriados.R>",
    "<version_cluster> <referencia>"))
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "registro_ref_agregado")
result <- rf_register_initial_aggregate_references(store, args[[2L]], args[[3L]],
  args[[4L]], args[[5L]], args[[6L]], cache)

cat("REFERENCIAS_AGREGADO_INICIALES_OK version=", result$reference_version,
  " cluster=", result$cluster_version, " clusters=", result$clusters,
  " feriados=", result$holidays, "\n", sep = "")
