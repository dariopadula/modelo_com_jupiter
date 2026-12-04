# Scoring ZL diario versionado.
#
# Valida los punteros activos, lee solo la particion mensual necesaria y
# publica las predicciones de un dia. No entrena ni lee la historia completa.

rf_zl_scoring_current <- function(store) {
  if (!rf_store_has(store, "scoring/zona_limpia/current.json")) return(NULL)
  pointer <- rf_store_json(store, "scoring/zona_limpia/current.json")
  rf_fields(pointer, c("contract_version", "version_id", "manifest_key",
    "manifest_sha256"), "Puntero scoring ZL")
  if (!identical(pointer$contract_version, "scoring_zl_pointer_v1")) {
    stop("Puntero scoring ZL invalido")
  }
  cache <- tempfile("scoring_zl_manifest_")
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(path, simplifyVector = TRUE)
  rf_fields(manifest, c("contract_version", "status", "version_id",
    "processed_version_id", "model_version", "reference_version",
    "cluster_version", "state_day", "predictions"), "Scoring ZL")
  if (!identical(manifest$contract_version, "scoring_zl_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(pointer$version_id, manifest$version_id)) {
    stop("Manifiesto scoring ZL invalido")
  }
  list(pointer = pointer, manifest = manifest)
}

rf_zl_source_feature_columns <- function(model) {
  derived <- c("porc_nbi_segmento", "porc_asentamiento_nbi_segmento",
    "porc_vivienda_inadecuada_segmento", "densidad_pob_km2",
    "cluster_multisegmento", "pct_posiciones_segmento_principal",
    "exceso_min_tiempo_periodo_pred_pos",
    "exceso_mean_tiempo_periodo_pred_pos",
    "exceso_max_tiempo_periodo_pred_pos",
    "exceso_min_tiempo_periodo_pred_trunc7",
    "exceso_mean_tiempo_periodo_pred_trunc7",
    "exceso_max_tiempo_periodo_pred_trunc7", "dia_semana",
    "fin_de_semana", "es_feriado", "vispera_feriado", "dia_habil")
  unique(c("cluster_id", "dia", "version_cluster", "cluster_existente_dia",
    setdiff(model$features_numericas, derived)))
}

# Localiza y valida la unica particion de features que contiene el dia.
rf_zl_feature_record <- function(processed, day, model) {
  month <- format(as.Date(day), "%Y%m")
  records <- rf_processed_records(processed$manifest$partitions)
  records <- Filter(function(record) {
    identical(as.character(record$table), "features") &&
      identical(as.character(record$anio_mes), month)
  }, records)

  if (length(records) != 1L) {
    stop("Particion ZL ausente o ambigua")
  }

  required_columns <- rf_zl_source_feature_columns(model)
  missing_columns <- setdiff(required_columns, as.character(records[[1L]]$columns))
  if (length(missing_columns)) {
    stop("Features ZL incompletas: ", paste(missing_columns, collapse = ", "))
  }

  records[[1L]]
}

rf_read_zl_day_features <- function(store, processed, day, model, cache) {
  day <- as.Date(day)
  columns <- rf_zl_source_feature_columns(model)
  record <- rf_zl_feature_record(processed, day, model)
  partition_path <- rf_processed_download(store, record, cache)
  data <- data.table::as.data.table(arrow::read_parquet(partition_path,
    col_select = tidyselect::all_of(columns)))
  data[, dia := data.table::as.IDate(dia)]
  data <- data[dia == data.table::as.IDate(day) & cluster_existente_dia == TRUE]
  data[, anio_mes := as.integer(format(dia, "%Y%m"))]
  if (!nrow(data) || anyDuplicated(data$cluster_id)) {
    stop("Dia ZL vacio o con clusters duplicados")
  }
  data
}

rf_zl_scoring_preflight <- function(store, cache, day) {
  day <- as.Date(day)
  if (length(day) != 1L || is.na(day)) stop("Dia ZL invalido")
  processed <- rf_processed_current(store)
  if (is.null(processed)) return(list(status = "bloqueado",
    reason = "derivados_current_ausente"))
  if (!rf_store_has(store, "modelos/zona_limpia/current.json")) {
    return(list(status = "bloqueado", reason = "modelo_zl_activo_ausente"))
  }
  if (!rf_store_has(store, "referencias/zona_limpia/current.json")) {
    return(list(status = "bloqueado", reason = "referencias_zl_ausentes"))
  }
  model <- rf_read_active_zl_model(store, file.path(cache, "modelo"))
  references <- rf_read_zl_references(store, file.path(cache, "referencias"))
  if (!identical(model$descriptor$cluster_version,
      references$manifest$cluster_version)) {
    stop("Modelo y referencias ZL usan versiones espaciales distintas")
  }
  if (day > as.Date(processed$manifest$processed_through)) {
    stop("Dia ZL posterior a los derivados activos")
  }
  rf_zl_feature_record(processed, day, model$bundle)

  list(status = "listo", day = day, processed = processed,
    model = model, references = references)
}

rf_write_zl_scoring <- function(store, predictions, plan, cache) {
  predictions <- data.table::as.data.table(predictions)
  if (!nrow(predictions) || anyDuplicated(predictions$cluster_id) ||
      data.table::uniqueN(predictions$dia_objetivo) != 1L) {
    stop("Predicciones ZL invalidas")
  }

  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  current <- rf_zl_scoring_current(store)
  previous <- if (is.null(current)) NULL else current$manifest$version_id
  staging <- tempfile("scoring_zl_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  prediction_path <- file.path(staging, "predictions.parquet")
  arrow::write_parquet(predictions, prediction_path, compression = "snappy")
  sha256 <- rf_model_file_sha256(prediction_path)
  object_key <- paste("scoring/zona_limpia/objects/predictions",
    paste0(sha256, ".parquet"), sep = "/")
  seed <- paste(previous, plan$processed$manifest$version_id,
    plan$model$descriptor$model_version, plan$references$manifest$reference_version,
    plan$day, sha256, sep = "|")
  version_id <- paste0("scoring_zl_", format(plan$day, "%Y%m%d"), "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE), 1L, 12L))
  manifest <- list(contract_version = "scoring_zl_store_v1", status = "ready",
    version_id = version_id, previous_version_id = previous,
    processed_version_id = plan$processed$manifest$version_id,
    model_id = "zl_problema", model_version = plan$model$descriptor$model_version,
    reference_version = plan$references$manifest$reference_version,
    cluster_version = plan$model$descriptor$cluster_version,
    state_day = as.character(plan$day), predictions = list(object_key = object_key,
      sha256 = sha256, row_count = nrow(predictions), format = "parquet"))
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("scoring/zona_limpia/versions", version_id,
    "manifest.json", sep = "/")
  if (!rf_store_has(store, object_key)) {
    rf_store_put(store, object_key, prediction_path)
  }
  if (!rf_store_has(store, manifest_key)) {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(contract_version = "scoring_zl_pointer_v1",
    version_id = version_id, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "scoring/zona_limpia/current.json", pointer_path)

  rf_zl_scoring_current(store)
}

rf_run_active_zl_scoring <- function(store, cache, day) {
  plan <- rf_zl_scoring_preflight(store, file.path(cache, "preflight"), day)
  if (!identical(plan$status, "listo")) stop("Scoring ZL bloqueado: ", plan$reason)
  current <- rf_zl_scoring_current(store)
  if (!is.null(current) && identical(as.Date(current$manifest$state_day), plan$day) &&
      identical(current$manifest$processed_version_id,
        plan$processed$manifest$version_id) &&
      identical(current$manifest$model_version,
        plan$model$descriptor$model_version) &&
      identical(current$manifest$reference_version,
        plan$references$manifest$reference_version)) {
    return(list(status = "sin_cambios", version_id = current$manifest$version_id,
      state_day = plan$day))
  }
  source <- rf_read_zl_day_features(store, plan$processed, plan$day,
    plan$model$bundle, file.path(cache, "features"))
  features <- rf_prepare_zl_features(source, plan$references$segment,
    plan$references$holidays, plan$model$bundle$features_numericas)
  predictions <- rf_score_zl(features, plan$model$bundle)
  predictions[, `:=`(timestamp_ejecucion = Sys.time(),
    estado_prediccion = "generada", target_app = "problema_zl",
    target_app_label = "Problema observado ZL",
    hay_zl_visita_efectiva = NA_integer_, problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_, estado_observacion_zl = "pendiente")]
  activated <- rf_write_zl_scoring(store, predictions, plan,
    file.path(cache, "salida"))
  list(status = "activado", version_id = activated$manifest$version_id,
    state_day = plan$day, predictions = nrow(predictions))
}
