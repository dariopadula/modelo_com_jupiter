# Construye productos de un dia desde los tres scorings activos.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_referencias_app.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 3L) {
  stop("Uso: construir_publicacion_activa_app.R <almacen> <dia> <destino_nuevo>")
}
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "constructor_publicacion")
result <- rf_build_active_app_publication(store, args[[2L]], args[[3L]], cache)

cat("PUBLICACION_APP_CONSTRUIDA_OK id=", result$publication_id,
  " day=", result$operational_day, " rows=", result$detail_rows,
  "\n", sep = "")
