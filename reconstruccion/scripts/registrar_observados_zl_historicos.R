# Inicializa la capa versionada de observados ZL.
# Reutiliza la tabla historica ya calculada y asigna solo el tramo posterior.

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

rf_read_raw_family <- function(store, current, family, months, cache) {
  records <- Filter(function(record) {
    identical(as.character(record$family), family) &&
      as.character(record$anio_mes) %in% months
  }, rf_raw_records(current$manifest$partitions))
  if (!length(records)) stop("No hay crudos para ", family)
  data.table::rbindlist(lapply(records, function(record) {
    rf_raw_existing_partition(store, record, cache)
  }), use.names = TRUE, fill = FALSE)
}

rf_seed_zl_observations <- function(path, closed_through) {
  dataset <- arrow::open_dataset(path, format = "parquet")
  required <- c("version_cluster", "cluster_id", "dia",
    "n_zl_visitas_efectivas", "n_zl_problema_comparable",
    "hay_zl_visita_efectiva", "hay_zl_problema_comparable")
  missing <- setdiff(required, names(dataset))
  if (length(missing)) {
    stop("Semilla ZL incompleta: ", paste(missing, collapse = ", "))
  }
  seed <- dataset |>
    dplyr::select(tidyselect::all_of(required)) |>
    dplyr::filter(hay_zl_visita_efectiva == TRUE,
      dia <= !!as.Date(closed_through)) |>
    dplyr::collect() |>
    data.table::as.data.table()
  seed[, dia := data.table::as.IDate(dia)]
  seed
}

run <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  if (!length(args) %in% 3:4) {
    stop(paste("Uso: registrar_observados_zl_historicos.R",
      "<zona_limpia_cluster_dia> <almacen> <closed_through> [config.dcf]"))
  }
  config <- rf_config(root, if (length(args) == 4L) args[[4L]] else NULL)
  store <- rf_store(config, "archive", args[[2L]])
  closed_through <- as.Date(args[[3L]])
  if (length(closed_through) != 1L || is.na(closed_through)) {
    stop("Cierre ZL invalido")
  }
  cache <- tempfile("registro_observados_zl_",
    tmpdir = config$values[["RF_RUNTIME_PATH"]])
  dir.create(cache, recursive = TRUE)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)

  seed <- rf_seed_zl_observations(args[[1L]], closed_through)
  if (!nrow(seed)) stop("La semilla ZL no contiene visitas efectivas")
  seed_through <- max(as.Date(seed$dia))
  observations <- seed

  if (seed_through < closed_through) {
    raw <- rf_raw_current(store)
    if (is.null(raw)) stop("No hay crudos activos para completar ZL")
    from <- seed_through + 1L
    com_months <- unique(format(seq(from, closed_through, by = "day"),
      "%Y%m"))
    all_levante_months <- unique(vapply(
      Filter(function(record) {
        identical(as.character(record$family), "levante")
      }, rf_raw_records(raw$manifest$partitions)),
      function(record) as.character(record$anio_mes), character(1)
    ))
    raw_com <- rf_read_raw_family(store, raw, "com", com_months,
      file.path(cache, "crudos_com"))
    raw_levante <- rf_read_raw_family(store, raw, "levante",
      all_levante_months, file.path(cache, "crudos_levante"))
    events <- rf_prepare_zl_observation_events(raw_com)
    events <- events[
      dia >= data.table::as.IDate(from) &
        dia <= data.table::as.IDate(closed_through)
    ]
    levante <- preparar_datos_levante(raw_levante,
      fecha_min = from, fecha_max = closed_through)
    reference <- rf_read_pipeline_reference(store,
      file.path(cache, "referencia"))
    position_map <- asignar_posiciones_levante_a_clusters(
      levante, reference$members
    )$contenedor_posicion_cluster_actual
    new_observations <- rf_build_zl_observations(
      events, levante, position_map,
      reference$manifest$cluster_version,
      unique(reference$members$cluster_id)
    )
    observations <- data.table::rbindlist(
      list(seed, new_observations), use.names = TRUE, fill = FALSE
    )
  }

  if (anyDuplicated(observations, by = c("dia", "cluster_id"))) {
    stop("El backfill ZL genero claves duplicadas")
  }
  result <- rf_write_zl_observations(
    store, observations, closed_through,
    paste0("backfill_historico_", format(closed_through, "%Y%m%d")),
    file.path(cache, "escritura")
  )
  cat("OBSERVADOS_ZL_HISTORICOS_OK version=", result$version_id,
    " closed_through=", as.character(result$closed_through),
    " rows=", result$rows, " status=", result$status, "\n", sep = "")
}

run()
