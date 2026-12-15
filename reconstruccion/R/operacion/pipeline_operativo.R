# Orquesta una actualizacion completa desde la entrega hasta la publicacion app.
# Las funciones de cada etapa conservan sus propios contratos y activan punteros
# solamente despues de validar sus artefactos.

rf_pipeline_local_path <- function(config, key) {
  file.path(config$root, config$values[[key]])
}

rf_pipeline_manifest_key <- function(config) {
  if (config$values[["INGESTA_INPUT_BACKEND"]] == "local") {
    return(config$values[["INGESTA_LOCAL_MANIFEST_KEY"]])
  }

  prefix <- sub("/+$", "", config$values[["INGESTA_S3_PREFIX"]])
  full_key <- config$values[["INGESTA_S3_MANIFEST_KEY"]]
  substring(full_key, nchar(prefix) + 2L)
}

rf_pipeline_stores <- function(config, store_ops = list()) {
  list(
    input = rf_store(config, "input",
      rf_pipeline_local_path(config, "INGESTA_LOCAL_ROOT"),
      ops = store_ops$input),
    processed = rf_store(config, "archive",
      rf_pipeline_local_path(config, "PIPELINE_LOCAL_ROOT"),
      ops = store_ops$processed),
    publication = rf_store(config, "pipeline",
      rf_pipeline_local_path(config, "APP_LOCAL_ROOT"),
      ops = store_ops$publication)
  )
}

rf_pipeline_provenance <- function(plan) {
  list(
    processed_version_id = plan$processed_version_id,
    scoring_com = plan$com$manifest$version_id,
    scoring_zl = plan$zl$manifest$version_id,
    scoring_aggregate = plan$aggregate$manifest$version_id,
    observations_zl = if (is.null(plan$observations_zl)) {
      NA_character_
    } else {
      plan$observations_zl$manifest$version_id
    },
    app_reference = plan$references$manifest$reference_version
  )
}

rf_pipeline_publication_id <- function(day, provenance) {
  seed <- digest::digest(provenance, algo = "sha256", serialize = TRUE)
  paste0("app_", format(as.Date(day), "%Y%m%d"), "_", substr(seed, 1L, 12L))
}

rf_pipeline_publication_matches <- function(store, cache, provenance,
    id = NULL) {
  if (is.null(id) && !rf_store_has(store, "current.json")) return(FALSE)
  if (!is.null(id) &&
      !rf_store_has(store, rf_app_shared_manifest_key(id)) &&
      !rf_store_has(store, paste0("versions/", id, "/inventory.json"))) {
    return(FALSE)
  }

  view <- rf_open_app_publication(store, cache, id)
  manifest <- readRDS(file.path(view$root, "publicacion.rds"))
  if (is.null(manifest$provenance) ||
      length(setdiff(names(provenance), names(manifest$provenance)))) {
    return(FALSE)
  }
  all(vapply(names(provenance), function(name) {
    identical(manifest$provenance[[name]], provenance[[name]])
  }, logical(1)))
}

rf_pipeline_months <- function(from, through) {
  from <- as.Date(from)
  through <- as.Date(through)
  if (is.na(from) || is.na(through) || from > through) stop("Rango mensual invalido")
  as.integer(format(seq(as.Date(format(from, "%Y-%m-01")),
    as.Date(format(through, "%Y-%m-01")), by = "month"), "%Y%m"))
}

rf_pipeline_update_processed <- function(store, delivery, day, cache,
    context_days = 90L) {
  current <- rf_processed_current(store)
  if (is.null(current)) stop("El almacen de derivados requiere un bootstrap previo")

  processed_through <- as.Date(current$manifest$processed_through)
  if (day < processed_through) {
    stop("El dia objetivo es anterior a los derivados activos")
  }
  if (day == processed_through) {
    return(list(status = "sin_cambios",
      version_id = current$manifest$version_id,
      processed_through = processed_through,
      observations_zl = NULL,
      observations_closed_through = NULL,
      observations_source_id = NULL))
  }

  checkpoint <- rf_processed_checkpoint(store, current,
    file.path(cache, "checkpoint"))
  reference <- rf_read_pipeline_reference(store,
    file.path(cache, "referencia"))
  if (!identical(as.character(checkpoint$version_cluster),
      as.character(reference$manifest$cluster_version))) {
    stop("La referencia pipeline no coincide con el checkpoint activo")
  }

  incremental_from <- processed_through + 1L
  com_months <- rf_pipeline_months(incremental_from, day)
  levante_months <- rf_pipeline_months(incremental_from - context_days, day)
  inputs <- list(
    raw_com = rf_read_raw_parquet(delivery$raw_com_path, com_months),
    raw_levante = rf_read_raw_parquet(delivery$raw_levante_path,
      levante_months),
    cluster_members_ref = reference$members,
    from = incremental_from,
    through = day,
    target_clusters = unique(reference$members$cluster_id),
    pilot_prediction_day = FALSE,
    daily_cutoffs = TRUE,
    levante_context_days = context_days,
    marks = list(
      source_id = delivery$delivery_id,
      timezone = "America/Montevideo",
      complete_through = delivery$com_complete_through,
      available_through_timestamp =
        delivery$levante_available_through_timestamp
    )
  )
  delta <- rf_process_raw_com_incremental_state(checkpoint, inputs)
  observations_zl <- delta$observations_zl
  delta$observations_zl <- NULL
  activation <- rf_update_processed_partitions(store, delta,
    file.path(cache, "escritura"))
  list(status = activation$status, version_id = activation$version_id,
    processed_through = as.Date(delta$processed_through),
    observations_zl = observations_zl,
    observations_closed_through = delivery$com_complete_through,
    observations_source_id = delivery$delivery_id)
}

rf_pipeline_publish_app <- function(processed_store, publication_store, day,
    cache) {
  plan <- rf_app_publication_preflight(processed_store,
    file.path(cache, "preflight"), day)
  if (!identical(plan$status, "listo")) {
    stop("Publicacion app bloqueada: ", plan$reason)
  }
  provenance <- rf_pipeline_provenance(plan)
  publication_id <- rf_pipeline_publication_id(day, provenance)

  if (rf_pipeline_publication_matches(publication_store,
      file.path(cache, "actual"), provenance)) {
    current_id <- rf_store_json(publication_store,
      "current.json")$publication_id
    return(list(status = "sin_cambios", version_id = current_id))
  }
  if (rf_pipeline_publication_matches(publication_store,
      file.path(cache, "existente"), provenance, publication_id)) {
    rf_activate_shared_app_version(publication_store, publication_id,
      file.path(cache, "activar_existente"))
    return(list(status = "activada_existente", version_id = publication_id))
  }

  output <- tempfile(paste0(publication_id, "_"),
    tmpdir = cache)
  on.exit(unlink(output, recursive = TRUE), add = TRUE)
  rf_build_active_app_publication(processed_store, day, output,
    file.path(cache, "construccion"))
  rf_publish_shared_app_version(output, publication_store, publication_id)
  rf_activate_shared_app_version(publication_store, publication_id,
    file.path(cache, "activacion"))
  list(status = "activada", version_id = publication_id)
}

rf_run_operational_pipeline <- function(config, through_day,
    context_days = 90L, store_ops = list()) {
  day <- as.Date(through_day)
  if (length(day) != 1L || is.na(day)) stop("Dia objetivo invalido")
  context_days <- as.integer(context_days)
  if (length(context_days) != 1L || is.na(context_days) || context_days < 0L) {
    stop("Contexto de levantes invalido")
  }

  runtime <- config$values[["RF_RUNTIME_PATH"]]
  dir.create(runtime, recursive = TRUE, showWarnings = FALSE)
  cache <- tempfile(paste0("pipeline_", format(day, "%Y%m%d"), "_"),
    tmpdir = runtime)
  dir.create(cache)
  on.exit(unlink(cache, recursive = TRUE), add = TRUE)
  stores <- rf_pipeline_stores(config, store_ops)

  delivery <- rf_materialize_delivery(stores$input,
    rf_pipeline_manifest_key(config), file.path(cache, "entrega"),
    context_days = context_days)
  archive <- rf_archive_delivery(delivery, stores$processed,
    file.path(cache, "archivo"), context_days = context_days)
  raw <- rf_reconcile_raw_delivery(stores$processed,
    delivery$delivery_id, file.path(cache, "crudos"))
  processed <- rf_pipeline_update_processed(stores$processed,
    delivery, day, file.path(cache, "derivados"), context_days)
  observations_zl <- if (is.null(processed$observations_zl)) {
    rf_zl_observations_current(stores$processed)
  } else {
    rf_write_zl_observations(stores$processed,
      processed$observations_zl,
      processed$observations_closed_through,
      processed$observations_source_id,
      file.path(cache, "observados_zl"))
    rf_zl_observations_current(stores$processed)
  }
  # La tabla de observaciones del bloque ya quedo persistida. No conservarla
  # durante scoring, porque en runtimes acotados duplica el pico de memoria.
  processed$observations_zl <- NULL
  invisible(gc())
  scoring_com <- rf_run_active_com_scoring(stores$processed,
    file.path(cache, "scoring_com"), day)
  invisible(gc())
  scoring_zl <- rf_run_active_zl_scoring(stores$processed,
    file.path(cache, "scoring_zl"), day)
  invisible(gc())
  scoring_aggregate <- rf_run_active_aggregate_scoring(stores$processed,
    file.path(cache, "scoring_agregado"), day)
  invisible(gc())
  publication <- rf_pipeline_publish_app(stores$processed,
    stores$publication, day, file.path(cache, "publicacion"))

  list(
    day = day,
    backend = stores$processed$backend,
    delivery_id = delivery$delivery_id,
    archive_status = archive$status,
    raw_version = raw$version_id,
    processed_version = processed$version_id,
    observations_zl = if (is.null(observations_zl)) {
      NA_character_
    } else {
      observations_zl$manifest$version_id
    },
    scoring_com = scoring_com$version_id,
    scoring_zl = scoring_zl$version_id,
    scoring_aggregate = scoring_aggregate$version_id,
    publication_status = publication$status,
    publication_version = publication$version_id
  )
}
