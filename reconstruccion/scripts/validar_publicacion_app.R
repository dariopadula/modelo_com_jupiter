# Valida coherencia de scores y referencias activos sin construir productos.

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
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) stop("Uso: validar_publicacion_app.R <almacen> <dia>")
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "preflight_publicacion")
result <- rf_app_publication_preflight(store, cache, args[[2L]])
if (!identical(result$status, "listo")) {
  stop("Publicacion app bloqueada: ", result$reason)
}
cat("PUBLICACION_APP_PREFLIGHT_READY day=", as.character(result$day),
  " processed=", result$processed_version_id,
  " cluster=", result$cluster_version, "\n", sep = "")
