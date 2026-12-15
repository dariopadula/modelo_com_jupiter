# Estado inicial y metadatos versionados del scoring COM. No puntua ni publica.

rf_empty_com_scoring_table <- function(table) {
  switch(table,
    predictions = data.table::data.table(
      cluster_id = character(), dia_objetivo = as.Date(character()),
      modelo_id = character(), version_modelo = character(),
      version_cluster = character(), pred_prob = double(), ranking_dia = integer()),
    controls = data.table::data.table(
      dia_objetivo = as.Date(character()), estado_prediccion = character(),
      motivo = character()),
    stop("Tabla scoring desconocida"))
}

rf_initialize_com_scoring_state <- function(features, bootstrap_day,
    com_complete_through, processed_version_id, model) {
  day <- data.table::as.IDate(bootstrap_day)
  closed <- data.table::as.IDate(com_complete_through)
  if (length(day) != 1L || is.na(day) || length(closed) != 1L || is.na(closed)) {
    stop("Bootstrap COM requiere fechas explicitas")
  }
  if (closed < day - 2L) stop("Cierre COM insuficiente para bootstrap D-2")
  rf_text(processed_version_id, "processed_version_id")
  rf_model_contract(model)
  if (!identical(model$model_id, "com_reclamo")) stop("Bootstrap requiere modelo COM")

  data <- data.table::copy(data.table::as.data.table(features))
  required <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos", "version_cluster")
  rf_fields(data, required, "Features de bootstrap")
  data[, dia := data.table::as.IDate(dia)]
  if (!nrow(data[dia == day])) stop("Dia de bootstrap ausente en features")
  if (max(data$dia) < day || any(data$version_cluster != model$cluster_version)) {
    stop("Features incompatibles con bootstrap/modelo")
  }
  state_closed <- min(closed, day - 2L)
  state <- rf_build_com_state(data[dia <= day], day, state_closed)
  date_columns <- names(state)[vapply(state, inherits, logical(1), "Date")]
  for (column in date_columns) {
    data.table::set(state, j = column,
      value = structure(as.numeric(state[[column]]), class = "Date"))
  }
  list(
    contract_version = "scoring_com_snapshot_v1",
    bootstrap = TRUE,
    processed_version_id = processed_version_id,
    model_id = model$model_id,
    model_version = model$model_version,
    cluster_version = model$cluster_version,
    state_day = as.Date(day),
    state_closed_through = as.Date(state_closed),
    state = state,
    predictions = rf_empty_com_scoring_table("predictions"),
    controls = rf_empty_com_scoring_table("controls")
  )
}

rf_validate_com_scoring_snapshot <- function(snapshot) {
  required <- c("contract_version", "bootstrap", "processed_version_id",
    "model_id", "model_version", "cluster_version", "state_day",
    "state_closed_through", "state", "predictions", "controls")
  rf_fields(snapshot, required, "Snapshot scoring COM")
  if (!identical(snapshot$contract_version, "scoring_com_snapshot_v1") ||
      !identical(snapshot$model_id, "com_reclamo")) {
    stop("Snapshot scoring COM invalido")
  }
  for (key in c("processed_version_id", "model_version", "cluster_version")) {
    rf_text(snapshot[[key]], key)
  }
  state <- data.table::as.data.table(snapshot$state)
  rf_fields(state, c("cluster_id", "fecha_estado",
    "fecha_reclamos_cerrada_hasta", "version_cluster"), "Estado scoring COM")
  state_days <- unique(as.Date(state$fecha_estado))
  closed_days <- unique(as.Date(state$fecha_reclamos_cerrada_hasta))
  if (!nrow(state) || anyDuplicated(state$cluster_id) ||
      length(state_days) != 1L ||
      !isTRUE(state_days == as.Date(snapshot$state_day)) ||
      length(closed_days) != 1L ||
      !isTRUE(closed_days == as.Date(snapshot$state_closed_through)) ||
      any(state$version_cluster != snapshot$cluster_version)) {
    stop("Estado scoring COM incoherente")
  }
  invisible(TRUE)
}

rf_scoring_artifact_contract <- function(record) {
  rf_fields(record, c("table", "object_key", "sha256", "row_count", "format"),
    "Artefacto scoring")
  if (!record$table %in% c("state", "predictions", "controls") ||
      !identical(record$format, "parquet") || length(record$row_count) != 1L ||
      is.na(record$row_count) || record$row_count < 0) {
    stop("Artefacto scoring invalido")
  }
  rf_model_object_key(record$object_key, "object_key")
  rf_sha256_text(record$sha256, "sha256 de artefacto")
  invisible(TRUE)
}

rf_scoring_manifest_contract <- function(manifest) {
  rf_fields(manifest, c("contract_version", "status", "version_id",
    "previous_version_id", "processed_version_id", "model_id", "model_version",
    "cluster_version", "state_day", "state_closed_through", "artifacts"),
    "Manifiesto scoring")
  if (!identical(manifest$contract_version, "scoring_com_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(manifest$model_id, "com_reclamo")) {
    stop("Manifiesto scoring invalido")
  }
  for (key in c("version_id", "processed_version_id", "model_version",
      "cluster_version")) rf_text(manifest[[key]], key)
  artifacts <- manifest$artifacts
  if (is.data.frame(artifacts)) {
    artifacts <- lapply(seq_len(nrow(artifacts)), function(i) as.list(artifacts[i, ]))
  }
  if (!is.list(artifacts) || length(artifacts) != 3L) {
    stop("Manifiesto scoring requiere tres artefactos")
  }
  invisible(lapply(artifacts, rf_scoring_artifact_contract))
  tables <- vapply(artifacts, function(x) x$table, character(1))
  if (!setequal(tables, c("state", "predictions", "controls")) ||
      anyDuplicated(tables)) stop("Tablas de scoring incompletas")
  invisible(TRUE)
}

rf_scoring_current <- function(store) {
  if (!rf_store_has(store, "scoring/com/current.json")) return(NULL)
  pointer <- rf_store_json(store, "scoring/com/current.json")
  rf_fields(pointer, c("contract_version", "version_id", "manifest_key",
    "manifest_sha256"),
    "Puntero scoring")
  if (!identical(pointer$contract_version, "scoring_com_pointer_v1")) {
    stop("Puntero scoring invalido")
  }
  cache <- tempfile("scoring_manifest_cache_")
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  manifest_path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
  rf_scoring_manifest_contract(manifest)
  if (!identical(pointer$version_id, manifest$version_id)) {
    stop("Puntero y manifiesto scoring no coinciden")
  }
  list(pointer = pointer, manifest = manifest)
}

rf_stage_com_scoring_artifact <- function(data, table, staging) {
  data <- data.table::as.data.table(data)
  path <- file.path(staging, paste0(table, ".parquet"))
  arrow::write_parquet(data, path, compression = "snappy")
  reread <- data.table::as.data.table(arrow::read_parquet(path))
  if (nrow(reread) != nrow(data) || !identical(names(reread), names(data))) {
    stop("Relectura scoring incompatible: ", table)
  }
  sha256 <- rf_model_file_sha256(path)
  list(table = table,
    object_key = paste("scoring/com/objects", table,
      paste0(sha256, ".parquet"), sep = "/"),
    sha256 = sha256, row_count = nrow(reread), format = "parquet",
    staged_path = path)
}

rf_public_scoring_artifact <- function(record) {
  record[setdiff(names(record), "staged_path")]
}

rf_write_com_scoring_snapshot <- function(store, snapshot, cache) {
  rf_validate_com_scoring_snapshot(snapshot)
  current <- rf_scoring_current(store)
  if (isTRUE(snapshot$bootstrap) && !is.null(current)) {
    stop("Bootstrap rechazado: ya existe estado de scoring")
  }
  previous_version_id <- if (is.null(current)) NULL else current$manifest$version_id
  staging <- tempfile("scoring_stage_", tmpdir = cache)
  dir.create(staging, recursive = TRUE)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  records <- lapply(c("state", "predictions", "controls"), function(table) {
    rf_stage_com_scoring_artifact(snapshot[[table]], table, staging)
  })
  public <- lapply(records, rf_public_scoring_artifact)
  seed <- list(previous_version_id = previous_version_id,
    processed_version_id = snapshot$processed_version_id,
    model_version = snapshot$model_version, state_day = snapshot$state_day,
    state_closed_through = snapshot$state_closed_through, artifacts = public)
  version_id <- paste0("scoring_", format(snapshot$state_day, "%Y%m%d"), "_",
    substr(digest::digest(seed, algo = "sha256"), 1L, 12L))
  manifest <- list(
    contract_version = "scoring_com_store_v1", status = "ready",
    version_id = version_id, previous_version_id = previous_version_id,
    processed_version_id = snapshot$processed_version_id,
    model_id = snapshot$model_id, model_version = snapshot$model_version,
    cluster_version = snapshot$cluster_version,
    state_day = as.character(snapshot$state_day),
    state_closed_through = as.character(snapshot$state_closed_through),
    artifacts = public
  )
  rf_scoring_manifest_contract(manifest)
  for (record in records) {
    if (!rf_store_has(store, record$object_key)) {
      rf_store_put(store, record$object_key, record$staged_path)
    }
    rf_download_model_artifact(store, record$object_key, record$sha256,
      cache, ".parquet")
  }
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("scoring/com/versions", version_id, "manifest.json", sep = "/")
  if (rf_store_has(store, manifest_key)) {
    rf_download_model_artifact(store, manifest_key, manifest_sha256, cache, ".json")
  } else {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(contract_version = "scoring_com_pointer_v1",
    version_id = version_id, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "scoring/com/current.json", pointer_path)
  confirmed <- rf_scoring_current(store)
  if (!identical(confirmed$manifest$version_id, version_id)) {
    stop("No se activo la version de scoring")
  }
  confirmed
}

rf_read_com_scoring_snapshot <- function(store, current, cache) {
  if (is.null(current)) current <- rf_scoring_current(store)
  if (is.null(current)) return(NULL)
  records <- current$manifest$artifacts
  if (is.data.frame(records)) {
    records <- lapply(seq_len(nrow(records)), function(i) as.list(records[i, ]))
  }
  tables <- list()
  for (record in records) {
    path <- rf_download_model_artifact(store, record$object_key, record$sha256,
      cache, ".parquet")
    data <- data.table::as.data.table(arrow::read_parquet(path))
    if (nrow(data) != record$row_count) stop("Conteo scoring incorrecto")
    tables[[record$table]] <- data
  }
  manifest <- current$manifest
  snapshot <- list(contract_version = "scoring_com_snapshot_v1",
    bootstrap = is.null(manifest$previous_version_id),
    processed_version_id = manifest$processed_version_id,
    model_id = manifest$model_id, model_version = manifest$model_version,
    cluster_version = manifest$cluster_version,
    state_day = as.Date(manifest$state_day),
    state_closed_through = as.Date(manifest$state_closed_through),
    state = tables$state, predictions = tables$predictions,
    controls = tables$controls)
  rf_validate_com_scoring_snapshot(snapshot)
  snapshot
}
