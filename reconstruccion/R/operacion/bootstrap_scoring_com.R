# Inicializa el primer estado versionado del scoring COM.
# Lee solo las columnas de estado de las particiones de features necesarias.

rf_com_bootstrap_feature_columns <- function() {
  c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos", "version_cluster")
}

rf_read_com_bootstrap_features <- function(store, processed, bootstrap_day,
    cache) {
  day <- as.Date(bootstrap_day)
  if (length(day) != 1L || is.na(day)) {
    stop("Bootstrap COM requiere un dia explicito")
  }
  rf_fields(processed$manifest, c("version_id", "partitions"),
    "Derivados para bootstrap")

  target_month <- format(day, "%Y%m")
  records <- rf_processed_records(processed$manifest$partitions)
  records <- Filter(function(record) {
    identical(as.character(record$table), "features") &&
      as.character(record$anio_mes) <= target_month
  }, records)
  if (!length(records)) {
    stop("No hay particiones de features para el dia de bootstrap")
  }
  record_months <- vapply(records, function(record) {
    as.character(record$anio_mes)
  }, character(1))
  records <- records[order(record_months)]

  columns <- rf_com_bootstrap_feature_columns()
  parts <- lapply(records, function(record) {
    missing_columns <- setdiff(columns, as.character(record$columns))
    if (length(missing_columns)) {
      stop("Particion de features incompleta: ",
        paste(missing_columns, collapse = ", "))
    }
    path <- rf_processed_download(store, record, cache)
    data <- data.table::as.data.table(arrow::read_parquet(path,
      col_select = tidyselect::all_of(columns)))
    data[, dia := data.table::as.IDate(dia)]
    data[dia <= data.table::as.IDate(day)]
  })
  features <- data.table::rbindlist(parts, use.names = TRUE, fill = FALSE)
  if (!nrow(features)) {
    stop("No hay features hasta el dia de bootstrap")
  }
  data.table::setorder(features, dia, cluster_id)
  features
}

rf_bootstrap_com_scoring <- function(store, cache, bootstrap_day) {
  day <- as.Date(bootstrap_day)
  if (length(day) != 1L || is.na(day)) {
    stop("Bootstrap COM requiere un dia explicito")
  }
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)

  plan <- rf_com_scoring_preflight(store,
    file.path(cache, "preflight"), day)
  if (!identical(plan$status, "listo")) {
    stop("Bootstrap COM bloqueado: ", plan$reason)
  }
  if (!identical(plan$mode, "bootstrap")) {
    stop("Bootstrap COM rechazado: ya existe estado de scoring")
  }

  processed <- rf_processed_current(store)
  active_model <- rf_read_active_com_model(store, file.path(cache, "modelo"))
  if (!identical(processed$manifest$version_id,
      plan$processed_version_id) ||
      !identical(active_model$descriptor$model_version,
        plan$model_version)) {
    stop("Derivados o modelo cambiaron despues del preflight")
  }

  features <- rf_read_com_bootstrap_features(store, processed, day,
    file.path(cache, "features"))
  snapshot <- rf_initialize_com_scoring_state(
    features = features,
    bootstrap_day = day,
    com_complete_through = plan$marks$com_complete_through,
    processed_version_id = plan$processed_version_id,
    model = active_model$descriptor
  )
  activated <- rf_write_com_scoring_snapshot(store, snapshot,
    file.path(cache, "salida"))

  list(
    status = "activado",
    version_id = activated$manifest$version_id,
    processed_version_id = plan$processed_version_id,
    model_version = plan$model_version,
    state_day = as.Date(snapshot$state_day),
    state_closed_through = as.Date(snapshot$state_closed_through),
    state_rows = nrow(snapshot$state)
  )
}
