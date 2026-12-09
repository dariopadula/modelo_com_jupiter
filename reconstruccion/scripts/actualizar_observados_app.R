# Publica una version nueva de la app con observados ZL actualizados.
# No recalcula predicciones, features ni modelos.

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
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))
source(file.path(root, "R/publicacion/actualizar_observados_app.R"))
source(file.path(root, "R/operacion/pipeline_operativo.R"))

run <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) > 1L) {
    stop("Uso: actualizar_observados_app.R [config.dcf]")
  }
  config <- rf_config(root, if (length(args)) args[[1L]] else NULL)
  processed_store <- rf_store(config, "archive",
    rf_pipeline_local_path(config, "PIPELINE_LOCAL_ROOT"))
  publication_store <- rf_store(config, "pipeline",
    rf_pipeline_local_path(config, "APP_LOCAL_ROOT"))
  observations <- rf_zl_observations_current(processed_store)
  if (is.null(observations)) stop("No hay observados ZL activos")
  current_id <- rf_store_json(publication_store,
    "current.json")$publication_id
  seed <- paste(current_id, observations$manifest$version_id, sep = "|")
  publication_id <- paste0("app_observados_",
    gsub("-", "", observations$manifest$closed_through), "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE),
      1L, 12L))
  runtime <- config$values[["RF_RUNTIME_PATH"]]
  cache <- tempfile("actualizar_observados_app_", tmpdir = runtime)
  dir.create(cache, recursive = TRUE)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  inventory_key <- paste0("versions/", publication_id,
    "/inventory.json")
  if (rf_store_has(publication_store, inventory_key)) {
    rf_activate_version(publication_store, publication_id,
      file.path(cache, "reactivacion"))
    cat("OBSERVADOS_APP_SIN_CAMBIOS version=", publication_id,
      " observations=", observations$manifest$version_id, "\n", sep = "")
    return(invisible(NULL))
  }

  view <- rf_open_publication(publication_store,
    file.path(cache, "publicacion_fuente"), current_id)
  publication_root <- rf_materialize_app_view(view)
  output <- file.path(cache, publication_id)
  result <- rf_refresh_app_observations(processed_store,
    publication_root, output, file.path(cache, "construccion"))
  rf_publish_version(output, publication_store, publication_id)
  rf_activate_version(publication_store, publication_id,
    file.path(cache, "activacion"))
  cat("OBSERVADOS_APP_ACTIVADOS version=", publication_id,
    " observations=", result$observations_version,
    " closed_through=", as.character(result$closed_through),
    " days=", result$updated_days,
    " visited_rows=", result$visited_rows,
    " unmatched_observations=", result$unmatched_observations,
    "\n", sep = "")
}

run()
