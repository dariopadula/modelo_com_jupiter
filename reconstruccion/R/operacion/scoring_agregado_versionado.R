# Scoring diario versionado del compuesto A0/P3.
#
# Lee un contexto acotado de features, fuerza el observado del dia objetivo a
# desconocido y publica resultados por segmento, barrio y Montevideo.

rf_aggregate_scoring_current <- function(store) {
  if (!rf_store_has(store, "scoring/agregado/current.json")) return(NULL)
  pointer <- rf_store_json(store, "scoring/agregado/current.json")
  rf_fields(pointer, c("contract_version", "version_id", "manifest_key",
    "manifest_sha256"), "Puntero scoring agregado")
  if (!identical(pointer$contract_version, "scoring_aggregate_pointer_v1")) {
    stop("Puntero scoring agregado invalido")
  }
  cache <- tempfile("scoring_aggregate_manifest_")
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(path, simplifyVector = TRUE)
  rf_fields(manifest, c("contract_version", "status", "version_id",
    "processed_version_id", "model_version", "reference_version",
    "cluster_version", "state_day", "outputs"), "Scoring agregado")
  if (!identical(manifest$contract_version, "scoring_aggregate_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(pointer$version_id, manifest$version_id)) {
    stop("Manifiesto scoring agregado invalido")
  }
  list(pointer = pointer, manifest = manifest)
}

rf_aggregate_source_columns <- function() {
  c("version_cluster", "cluster_id", "dia", "cluster_existente_dia",
    "tuvo_reclamo", "mean_tiempo_desde_ultimo_levante_pred",
    "mean_levante_periodo", "mean_ratio_tiempo_periodo_pred")
}

rf_aggregate_feature_records <- function(processed, day,
    context_days = 130L) {
  day <- as.Date(day)
  context_from <- day - as.integer(context_days)
  months <- unique(format(seq(context_from, day, by = "day"), "%Y%m"))
  records <- rf_processed_records(processed$manifest$partitions)
  records <- Filter(function(record) {
    identical(as.character(record$table), "features") &&
      as.character(record$anio_mes) %in% months
  }, records)
  record_months <- vapply(records, function(record) {
    as.character(record$anio_mes)
  }, character(1))
  if (!setequal(record_months, months) || anyDuplicated(record_months)) {
    stop("Contexto mensual incompleto para scoring agregado")
  }
  required <- rf_aggregate_source_columns()
  for (record in records) {
    missing <- setdiff(required, as.character(record$columns))
    if (length(missing)) {
      stop("Features agregado incompletas: ", paste(missing, collapse = ", "))
    }
  }
  list(records = records, context_from = context_from)
}

rf_read_aggregate_context <- function(store, processed, day, cache,
    context_days = 130L) {
  inventory <- rf_aggregate_feature_records(processed, day, context_days)
  columns <- rf_aggregate_source_columns()
  parts <- lapply(inventory$records, function(record) {
    path <- rf_processed_download(store, record, cache)
    data.table::as.data.table(arrow::read_parquet(path,
      col_select = tidyselect::all_of(columns)))
  })
  data <- data.table::rbindlist(parts, use.names = TRUE, fill = FALSE)
  data[, dia := data.table::as.IDate(dia)]
  data <- data[
    dia >= data.table::as.IDate(inventory$context_from) &
      dia <= data.table::as.IDate(day) & cluster_existente_dia == TRUE
  ]
  if (!nrow(data[dia == data.table::as.IDate(day)]) ||
      anyDuplicated(data[, .(cluster_id, dia)])) {
    stop("Contexto agregado vacio o con claves duplicadas")
  }
  data[dia == data.table::as.IDate(day), tuvo_reclamo := NA_integer_]
  data[]
}

rf_aggregate_scoring_preflight <- function(store, cache, day) {
  day <- as.Date(day)
  if (length(day) != 1L || is.na(day)) stop("Dia agregado invalido")
  processed <- rf_processed_current(store)
  if (is.null(processed)) {
    return(list(status = "bloqueado", reason = "derivados_current_ausente"))
  }
  if (!rf_store_has(store, "modelos/agregado/current.json")) {
    return(list(status = "bloqueado", reason = "modelo_agregado_activo_ausente"))
  }
  if (!rf_store_has(store, "referencias/agregado/current.json")) {
    return(list(status = "bloqueado", reason = "referencias_agregado_ausentes"))
  }
  model <- rf_read_active_aggregate_model(store, file.path(cache, "modelo"))
  references <- rf_read_aggregate_references(store,
    file.path(cache, "referencias"))
  if (!identical(model$descriptor$cluster_version,
      references$manifest$cluster_version)) {
    stop("Modelo y referencias agregado usan versiones espaciales distintas")
  }
  if (day > as.Date(processed$manifest$processed_through)) {
    stop("Dia agregado posterior a los derivados activos")
  }
  if (day <= as.Date(model$bundle$a0_trained_until)) {
    stop("El scoring operativo agregado requiere una fecha posterior al train")
  }
  inventory <- rf_aggregate_feature_records(processed, day)
  list(status = "listo", day = day, processed = processed, model = model,
    references = references, context_from = inventory$context_from)
}

rf_aggregate_output_record <- function(store, data, name, staging) {
  path <- file.path(staging, paste0(name, ".parquet"))
  arrow::write_parquet(data, path, compression = "snappy")
  sha256 <- rf_model_file_sha256(path)
  key <- paste("scoring/agregado/objects", name,
    paste0(sha256, ".parquet"), sep = "/")
  if (!rf_store_has(store, key)) {
    rf_store_put(store, key, path)
  }
  list(object_key = key, sha256 = sha256, row_count = nrow(data),
    format = "parquet")
}

rf_write_aggregate_scoring <- function(store, result, plan, cache) {
  if (!nrow(result$segmento) || !nrow(result$barrio) ||
      nrow(result$montevideo) != 1L) {
    stop("Salidas agregadas vacias o invalidas")
  }
  if (anyDuplicated(result$segmento[, .(dia_objetivo, barrio, segmento)]) ||
      anyDuplicated(result$barrio[, .(dia_objetivo, barrio)])) {
    stop("Salidas agregadas con claves duplicadas")
  }
  if (abs(result$montevideo$predicho - sum(result$barrio$predicho)) > 1e-6) {
    stop("Predicciones barriales no suman a Montevideo")
  }
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  staging <- tempfile("scoring_aggregate_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  current <- rf_aggregate_scoring_current(store)
  previous <- if (is.null(current)) NULL else current$manifest$version_id
  outputs <- list(
    segmento = rf_aggregate_output_record(store, result$segmento,
      "segmento", staging),
    barrio = rf_aggregate_output_record(store, result$barrio, "barrio", staging),
    montevideo = rf_aggregate_output_record(store, result$montevideo,
      "montevideo", staging)
  )
  seed <- paste(previous, plan$processed$manifest$version_id,
    plan$model$descriptor$model_version,
    plan$references$manifest$reference_version, plan$day,
    vapply(outputs, function(output) output$sha256, character(1)), collapse = "|")
  version_id <- paste0("scoring_aggregate_", format(plan$day, "%Y%m%d"), "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE), 1L, 12L))
  manifest <- list(contract_version = "scoring_aggregate_store_v1",
    status = "ready", version_id = version_id,
    previous_version_id = previous,
    processed_version_id = plan$processed$manifest$version_id,
    model_id = "com_agregado",
    model_version = plan$model$descriptor$model_version,
    reference_version = plan$references$manifest$reference_version,
    cluster_version = plan$model$descriptor$cluster_version,
    state_day = as.character(plan$day),
    context_from = as.character(plan$context_from), outputs = outputs)
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("scoring/agregado/versions", version_id,
    "manifest.json", sep = "/")
  if (!rf_store_has(store, manifest_key)) {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(contract_version = "scoring_aggregate_pointer_v1",
    version_id = version_id, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "scoring/agregado/current.json", pointer_path)
  rf_aggregate_scoring_current(store)
}

rf_run_active_aggregate_scoring <- function(store, cache, day) {
  plan <- rf_aggregate_scoring_preflight(store,
    file.path(cache, "preflight"), day)
  if (!identical(plan$status, "listo")) {
    stop("Scoring agregado bloqueado: ", plan$reason)
  }
  current <- rf_aggregate_scoring_current(store)
  if (!is.null(current) &&
      identical(as.Date(current$manifest$state_day), plan$day) &&
      identical(current$manifest$processed_version_id,
        plan$processed$manifest$version_id) &&
      identical(current$manifest$model_version,
        plan$model$descriptor$model_version) &&
      identical(current$manifest$reference_version,
        plan$references$manifest$reference_version)) {
    return(list(status = "sin_cambios",
      version_id = current$manifest$version_id, state_day = plan$day))
  }
  source <- rf_read_aggregate_context(store, plan$processed, plan$day,
    file.path(cache, "features"))
  calendar <- list(train = integer(), valid = integer(), test = integer())
  prepared <- rf_build_aggregate(source, plan$references$geography, calendar,
    plan$references$holidays, include_outside_split = TRUE)
  base <- prepared$p3_base[
    dia_objetivo == data.table::as.IDate(plan$day)
  ]
  result <- rf_score_aggregate(base, plan$model$bundle)
  activated <- rf_write_aggregate_scoring(store, result, plan,
    file.path(cache, "salida"))
  list(status = "activado", version_id = activated$manifest$version_id,
    state_day = plan$day, segmentos = nrow(result$segmento),
    barrios = nrow(result$barrio))
}
