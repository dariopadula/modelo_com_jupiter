# Estado inicial y metadatos versionados del scoring COM. No puntua ni publica.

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
    predictions = data.table::data.table(),
    controls = data.table::data.table()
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
  if (!nrow(state) || anyDuplicated(state$cluster_id) ||
      !identical(unique(as.Date(state$fecha_estado)), as.Date(snapshot$state_day)) ||
      !identical(unique(as.Date(state$fecha_reclamos_cerrada_hasta)),
        as.Date(snapshot$state_closed_through)) ||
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
  rf_fields(pointer, c("contract_version", "version_id", "manifest_key"),
    "Puntero scoring")
  if (!identical(pointer$contract_version, "scoring_com_pointer_v1")) {
    stop("Puntero scoring invalido")
  }
  manifest <- rf_store_json(store, pointer$manifest_key)
  rf_scoring_manifest_contract(manifest)
  if (!identical(pointer$version_id, manifest$version_id)) {
    stop("Puntero y manifiesto scoring no coinciden")
  }
  list(pointer = pointer, manifest = manifest)
}
