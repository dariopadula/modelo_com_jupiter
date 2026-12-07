# Valida semilla, corte final y equivalencia de los adaptadores por bloques.
# No construye, publica ni activa una version.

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
source(file.path(root, "R/registro/registro_modelo_zl.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_modelo_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))
source(file.path(root, "R/registro/registro_referencias_app.R"))
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "R/features/zl_receta.R"))
source(file.path(root, "R/modelos/zl_xgboost.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/ejecutor_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))
source(file.path(root, "R/operacion/pipeline_operativo.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))

run <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (!length(args) %in% 2:3) {
    stop(paste("Uso: validar_historico_app.R <publicacion_semilla>",
      "<dia_hasta> [config.dcf]"))
  }
  config_file <- if (length(args) == 3L) args[[3L]] else NULL
  config <- rf_config(root, config_file)
  store <- rf_store(config, "archive",
    rf_pipeline_local_path(config, "PIPELINE_LOCAL_ROOT"))
  runtime <- config$values[["RF_RUNTIME_PATH"]]
  dir.create(runtime, recursive = TRUE, showWarnings = FALSE)
  cache <- tempfile("validacion_historica_", tmpdir = runtime)
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  plan <- rf_historic_app_preflight(store, args[[1L]], args[[2L]],
    file.path(cache, "preflight"))
  processed <- rf_processed_current(store)
  rf_validate_historic_endpoint(store, processed, plan,
    file.path(cache, "endpoint"))

  cat("HISTORICO_APP_PREFLIGHT_READY from=", as.character(plan$from),
    " through=", as.character(plan$through),
    " mode=bloque\n", sep = "")
}

run()
