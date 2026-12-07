# Extiende una publicacion historica validada y activa el resultado.
# Los scores nuevos se calculan como bloque unico, no dia por dia.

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
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/modelos/com_logistico.R"))
source(file.path(root, "R/modelos/zl_xgboost.R"))
source(file.path(root, "R/modelos/agregado_a0_p3.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/ejecutor_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_zl_versionado.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))
source(file.path(root, "R/operacion/pipeline_operativo.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))

run <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (!length(args) %in% 2:3) {
    stop(paste("Uso: reconstruir_historico_app.R <publicacion_semilla>",
      "<dia_hasta> [config.dcf]"))
  }
  config_file <- if (length(args) == 3L) args[[3L]] else NULL
  config <- rf_config(root, config_file)
  processed_store <- rf_store(config, "archive",
    rf_pipeline_local_path(config, "PIPELINE_LOCAL_ROOT"))
  publication_store <- rf_store(config, "pipeline",
    rf_pipeline_local_path(config, "APP_LOCAL_ROOT"))
  runtime <- config$values[["RF_RUNTIME_PATH"]]
  dir.create(runtime, recursive = TRUE, showWarnings = FALSE)
  cache <- tempfile("reconstruccion_historica_", tmpdir = runtime)
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  through <- as.Date(args[[2L]])
  if (length(through) != 1L || is.na(through)) stop("Dia final invalido")
  seed_manifest <- readRDS(file.path(args[[1L]], "publicacion.rds"))
  seed_through <- as.Date(seed_manifest$operational_day)
  provenance_seed <- list(seed = seed_manifest$publication_id,
    from = as.character(seed_through + 1L), through = as.character(through))
  publication_id <- paste0("app_historico_", format(through, "%Y%m%d"), "_",
    substr(digest::digest(provenance_seed, algo = "sha256"), 1L, 12L))
  inventory_key <- paste0("versions/", publication_id, "/inventory.json")
  if (rf_store_has(publication_store, inventory_key)) {
    rf_activate_version(publication_store, publication_id,
      file.path(cache, "reactivacion"))
    view <- rf_open_publication(publication_store,
      file.path(cache, "lectura_existente"), publication_id)
    existing <- readRDS(file.path(view$root, "publicacion.rds"))
    cat("HISTORICO_APP_SIN_CAMBIOS version=", publication_id,
      " from=", min(existing$dates),
      " through=", existing$operational_day,
      " days=", length(existing$dates),
      " rows=", existing$detail_rows, "\n", sep = "")
    return(invisible(existing))
  }
  output <- file.path(cache, publication_id)

  manifest <- rf_build_historic_app_publication(processed_store, args[[1L]],
    through, output, file.path(cache, "construccion"))
  rf_publish_version(output, publication_store, publication_id)
  rf_activate_version(publication_store, publication_id,
    file.path(cache, "activacion"))

  cat("HISTORICO_APP_ACTIVADO version=", publication_id,
    " from=", min(manifest$dates),
    " through=", manifest$operational_day,
    " days=", length(manifest$dates),
    " rows=", manifest$detail_rows, "\n", sep = "")
}

run()
