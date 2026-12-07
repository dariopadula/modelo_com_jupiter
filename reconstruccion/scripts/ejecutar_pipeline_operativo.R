# Ejecuta ingesta, derivados, tres scorings y publicacion para un corte.
# Uso: <dia_objetivo> [config.dcf|context_days] [context_days].

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/acceso/cargar_acceso.R"))
source(file.path(root, "R/ingesta/cargar_componentes.R"))
rf_load_access(root)
rf_load_com_components(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_referencia_pipeline.R"))
source(file.path(root, "R/registro/registro_modelo_zl.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_modelo_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_app.R"))
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "R/features/zl_receta.R"))
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/modelos/com_logistico.R"))
source(file.path(root, "R/modelos/zl_xgboost.R"))
source(file.path(root, "R/modelos/agregado_a0_p3.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_incremental_com.R"))
source(file.path(root, "R/operacion/ejecutor_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))
source(file.path(root, "R/operacion/pipeline_operativo.R"))

args <- commandArgs(trailingOnly = TRUE)
if (!length(args) %in% 1:3) {
  stop(paste("Uso: ejecutar_pipeline_operativo.R <dia_objetivo>",
    "[config.dcf|context_days] [context_days]"))
}
second_is_context <- length(args) == 2L && grepl("^[0-9]+$", args[[2L]])
config_file <- if (length(args) >= 2L && !second_is_context) args[[2L]] else NULL
context_days <- if (second_is_context) {
  as.integer(args[[2L]])
} else if (length(args) >= 3L) {
  as.integer(args[[3L]])
} else {
  90L
}
config <- rf_config(root, config_file)
result <- rf_run_operational_pipeline(config, args[[1L]], context_days)

cat(
  "PIPELINE_OPERATIVO_OK",
  " day=", as.character(result$day),
  " backend=", result$backend,
  " delivery=", result$delivery_id,
  " raw=", result$raw_version,
  " processed=", result$processed_version,
  " scoring_com=", result$scoring_com,
  " scoring_zl=", result$scoring_zl,
  " scoring_aggregate=", result$scoring_aggregate,
  " publication=", result$publication_version,
  " publication_status=", result$publication_status,
  "\n",
  sep = ""
)
