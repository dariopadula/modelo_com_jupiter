# Agrega un bloque a derivados versionados y reemplaza solo meses afectados.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/ingesta/cargar_componentes.R"))
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
rf_load_com_components(root)

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 7L) {
  stop(paste("Uso: actualizar_datos_com.R <almacen_procesado> <com.parquet>",
    "<levante.parquet> <referencia> <version> <desde> <hasta>"))
}
from <- as.Date(args[[6L]])
through <- as.Date(args[[7L]])
if (anyNA(c(from, through)) || from > through) stop("Rango incremental invalido")
config <- rf_config(root)
store <- rf_store(config, "archive", args[[1L]])
cache <- file.path(config$values[["RF_RUNTIME_PATH"]], "cache_derivados_versionados")
dir.create(cache, recursive = TRUE, showWarnings = FALSE)

measure_enabled <- identical(Sys.getenv("RF_MEDIR_ETAPAS"), "1")
measure <- function(stage, expression) {
  if (!measure_enabled) return(force(expression))
  start <- proc.time()[["elapsed"]]
  result <- force(expression)
  message(sprintf("TIEMPO_ETAPA %s %.2f s", stage,
    proc.time()[["elapsed"]] - start))
  result
}

current <- rf_processed_current(store)
if (is.null(current)) stop("Inicializar primero el almacen de derivados versionados")
checkpoint <- measure("lectura_checkpoint",
  rf_processed_checkpoint(store, current, cache))
version <- args[[5L]]
reference <- measure("lectura_referencia", dplyr::collect(dplyr::filter(
  arrow::open_dataset(args[[4L]]), version_cluster == !!version)))
if (!nrow(reference)) stop("No hay referencia para la version solicitada")
inputs <- list(
  raw_com = measure("lectura_com", rf_read_raw_parquet(args[[2L]])),
  raw_levante = measure("lectura_levantes", rf_read_raw_parquet(args[[3L]])),
  cluster_members_ref = reference,
  from = from,
  through = through,
  target_clusters = unique(reference$cluster_id),
  pilot_prediction_day = FALSE,
  daily_cutoffs = TRUE,
  marks = list(
    source_id = "incremento_octubre_parquet",
    timezone = "America/Montevideo",
    complete_through = NULL,
    available_through_timestamp = NULL
  )
)
result <- rf_process_raw_com_incremental_state(checkpoint, inputs, medir = measure)
activation <- measure("escritura_particiones",
  rf_update_processed_partitions(store, result, cache))
cat("COM_INCREMENTAL_PARQUET_OK: desde=", format(from), " hasta=", format(through),
  " assignments=", nrow(result$assignments),
  " base=", nrow(result$base),
  " features=", nrow(result$features),
  " cierre=", result$closure_status,
  " version=", activation$version_id, "\n", sep = "")
