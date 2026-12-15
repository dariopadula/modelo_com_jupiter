# Continua el scoring COM desde el snapshot activo y publica otro inmutable.
# Lee solo la tabla features, hasta el dia solicitado y con columnas acotadas.

rf_com_runtime_derived_features <- function() {
  c(
    "historia_observada_7_29", "historia_observada_30_89",
    "historia_observada_90_179", "historia_observada_180_mas",
    "dias_desde_ultimo_reclamo_o_inicio_trunc_90"
  )
}

rf_com_incremental_feature_columns <- function(model) {
  derived <- rf_com_runtime_derived_features()
  required_model_columns <- setdiff(
    as.character(model$features_modelo),
    derived
  )
  derived_inputs <- if (any(as.character(model$features_modelo) %in% derived)) {
    c("dias_desde_ultimo_reclamo_o_inicio")
  } else character()
  unique(c(
    "cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos", "version_cluster",
    "dias_historia_observada_cluster", derived_inputs,
    required_model_columns
  ))
}

rf_read_com_incremental_features <- function(store, processed, through_day,
    model, cache, from_day = NULL) {
  if (!is.null(from_day)) from_day <- as.Date(from_day)
  day <- as.Date(through_day)
  if (length(day) != 1L || is.na(day) ||
      (!is.null(from_day) && (length(from_day) != 1L || is.na(from_day) ||
        from_day > day))) {
    stop("Scoring COM requiere un rango explicito")
  }
  rf_fields(processed$manifest, c("version_id", "processed_through",
    "partitions"), "Derivados para scoring")
  if (day > as.Date(processed$manifest$processed_through)) {
    stop("Dia final posterior a los derivados activos")
  }

  first_month <- if (is.null(from_day)) NULL else format(from_day, "%Y%m")
  target_month <- format(day, "%Y%m")
  records <- rf_processed_records(processed$manifest$partitions)
  records <- Filter(function(record) {
    identical(as.character(record$table), "features") &&
      (is.null(first_month) || as.character(record$anio_mes) >= first_month) &&
      as.character(record$anio_mes) <= target_month
  }, records)
  if (!length(records)) {
    stop("No hay particiones de features para continuar el scoring")
  }
  record_months <- vapply(records, function(record) {
    as.character(record$anio_mes)
  }, character(1))
  records <- records[order(record_months)]

  columns <- rf_com_incremental_feature_columns(model)
  parts <- lapply(records, function(record) {
    missing_columns <- setdiff(columns, as.character(record$columns))
    if (length(missing_columns)) {
      stop("Particion de features incompleta para el modelo activo: ",
        paste(missing_columns, collapse = ", "))
    }
    path <- rf_processed_download(store, record, cache)
    data <- data.table::as.data.table(arrow::read_parquet(path,
      col_select = tidyselect::all_of(columns)))
    data[, dia := data.table::as.IDate(dia)]
    if (is.null(from_day)) {
      data[dia <= data.table::as.IDate(day)]
    } else {
      data[dia >= data.table::as.IDate(from_day) &
        dia <= data.table::as.IDate(day)]
    }
  })
  features <- data.table::rbindlist(parts, use.names = TRUE, fill = FALSE)
  if (!nrow(features[dia == data.table::as.IDate(day)])) {
    stop("Dia final ausente en las features activas")
  }
  data.table::setorder(features, dia, cluster_id)
  features
}

rf_merge_com_scoring_controls <- function(previous, updates) {
  previous <- data.table::copy(data.table::as.data.table(previous))
  updates <- data.table::copy(data.table::as.data.table(updates))
  if (!nrow(updates)) return(previous)
  updates[, dia_objetivo := as.Date(dia_objetivo)]
  if (anyDuplicated(updates$dia_objetivo)) {
    stop("Controles incrementales duplicados por dia")
  }
  if (nrow(previous)) {
    previous[, dia_objetivo := as.Date(dia_objetivo)]
    previous <- previous[!dia_objetivo %in% updates$dia_objetivo]
  }
  result <- data.table::rbindlist(list(previous, updates),
    use.names = TRUE, fill = TRUE)
  data.table::setorder(result, dia_objetivo)
  result
}

rf_com_scoring_tables_equal <- function(left, right) {
  isTRUE(all.equal(
    as.data.frame(left), as.data.frame(right),
    check.attributes = FALSE, tolerance = 0
  ))
}

rf_run_active_com_scoring <- function(store, cache, through_day) {
  day <- as.Date(through_day)
  if (length(day) != 1L || is.na(day)) {
    stop("Scoring COM requiere un dia final explicito")
  }
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)

  plan <- rf_com_scoring_preflight(store, file.path(cache, "preflight"))
  if (!identical(plan$status, "listo")) {
    stop("Scoring COM bloqueado: ", plan$reason)
  }
  if (!identical(plan$mode, "incremental")) {
    stop("Scoring COM incremental requiere un bootstrap previo")
  }
  if (day < as.Date(plan$state_day) ||
      day > as.Date(plan$processed_through)) {
    stop("Dia final incompatible con estado o derivados activos")
  }

  processed <- rf_processed_current(store)
  active_model <- rf_read_active_com_model(store, file.path(cache, "modelo"))
  current <- rf_scoring_current(store)
  previous <- rf_read_com_scoring_snapshot(store, current,
    file.path(cache, "estado_previo"))
  if (!identical(processed$manifest$version_id,
      plan$processed_version_id) ||
      !identical(active_model$descriptor$model_version,
        plan$model_version) ||
      !identical(current$manifest$version_id, plan$scoring_version_id)) {
    stop("Derivados, modelo o estado cambiaron despues del preflight")
  }

  open_observations <- if (!"estado_observacion" %in%
      names(previous$predictions)) {
    rep(TRUE, nrow(previous$predictions))
  } else {
    is.na(previous$predictions$estado_observacion) |
      previous$predictions$estado_observacion != "cerrado"
  }
  pending_observations <- nrow(previous$predictions) > 0L &&
    "dia_objetivo" %in% names(previous$predictions) &&
    any(as.Date(previous$predictions$dia_objetivo) <=
      plan$marks$com_complete_through & open_observations)
  if (day == as.Date(previous$state_day) && !pending_observations) {
    return(list(status = "sin_cambios",
      version_id = current$manifest$version_id,
      state_day = as.Date(previous$state_day)))
  }

  feature_from <- as.Date(previous$state_closed_through) + 1L
  features <- rf_read_com_incremental_features(store, processed,
    day, active_model$bundle, file.path(cache, "features"),
    from_day = feature_from)
  result <- rf_run_com_incremental(
    features = features,
    model = active_model$bundle,
    state = previous$state,
    predictions = previous$predictions,
    marks = plan$marks,
    through_day = day
  )
  controls <- rf_merge_com_scoring_controls(previous$controls,
    result$controls)
  unchanged <- result$state_day == previous$state_day &&
    result$state_closed_through == previous$state_closed_through &&
    rf_com_scoring_tables_equal(result$state, previous$state) &&
    rf_com_scoring_tables_equal(result$predictions, previous$predictions) &&
    rf_com_scoring_tables_equal(controls, previous$controls)
  if (unchanged) {
    return(list(status = "sin_cambios",
      version_id = current$manifest$version_id,
      state_day = as.Date(previous$state_day)))
  }

  snapshot <- list(
    contract_version = "scoring_com_snapshot_v1",
    bootstrap = FALSE,
    processed_version_id = plan$processed_version_id,
    model_id = active_model$descriptor$model_id,
    model_version = active_model$descriptor$model_version,
    cluster_version = active_model$descriptor$cluster_version,
    state_day = as.Date(result$state_day),
    state_closed_through = as.Date(result$state_closed_through),
    state = result$state,
    predictions = result$predictions,
    controls = controls
  )

  latest <- rf_scoring_current(store)
  if (!identical(latest$manifest$version_id, current$manifest$version_id)) {
    stop("El estado activo cambio durante la ejecucion")
  }
  activated <- rf_write_com_scoring_snapshot(store, snapshot,
    file.path(cache, "salida"))
  list(
    status = "activado",
    version_id = activated$manifest$version_id,
    previous_version_id = current$manifest$version_id,
    state_day = as.Date(snapshot$state_day),
    state_closed_through = as.Date(snapshot$state_closed_through),
    predictions = nrow(snapshot$predictions),
    controls = nrow(snapshot$controls)
  )
}
