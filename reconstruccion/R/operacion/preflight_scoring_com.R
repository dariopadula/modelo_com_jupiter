# Conecta metadatos del pipeline y decide si el scoring puede ejecutarse.
# No lee features completas, no puntua y no escribe objetos canonicos.

rf_com_scoring_preflight_plan <- function(processed, checkpoint, raw, archive,
    active_model, scoring = NULL, bootstrap_day = NULL) {
  marks <- rf_scoring_com_marks_from_archive(archive)
  base <- list(processed_version_id = processed$manifest$version_id,
    processed_through = as.Date(processed$manifest$processed_through),
    delivery_id = raw$manifest$delivery_id,
    model_version = active_model$descriptor$model_version,
    cluster_version = active_model$descriptor$cluster_version)
  if (!identical(as.character(checkpoint$version_cluster),
      active_model$descriptor$cluster_version)) {
    stop("Modelo y derivados usan versiones espaciales distintas")
  }
  if (!identical(marks$status, "listo")) {
    return(c(list(status = "bloqueado", reason = marks$reason), base))
  }
  if (is.null(scoring)) {
    if (is.null(bootstrap_day)) {
      return(c(list(status = "bloqueado", reason = "bootstrap_day_requerido"), base))
    }
    day <- as.Date(bootstrap_day)
    if (length(day) != 1L || is.na(day) || day > base$processed_through ||
        marks$marks$com_complete_through < day - 2L) {
      stop("Dia de bootstrap incompatible con derivados/cierre")
    }
    return(c(list(status = "listo", mode = "bootstrap",
      bootstrap_day = day, marks = marks$marks), base))
  }
  manifest <- scoring$manifest
  if (!identical(manifest$model_version, active_model$descriptor$model_version) ||
      !identical(manifest$cluster_version, active_model$descriptor$cluster_version) ||
      as.Date(manifest$state_day) > base$processed_through) {
    stop("Estado previo incompatible con modelo/derivados")
  }
  c(list(status = "listo", mode = "incremental",
    scoring_version_id = manifest$version_id,
    state_day = as.Date(manifest$state_day), marks = marks$marks), base)
}

rf_com_scoring_preflight <- function(store, cache, bootstrap_day = NULL) {
  processed <- rf_processed_current(store)
  if (is.null(processed)) return(list(status = "bloqueado",
    reason = "derivados_current_ausente"))
  raw <- rf_raw_current(store)
  if (is.null(raw)) return(list(status = "bloqueado",
    reason = "crudos_current_ausente"))
  archive_key <- paste("archivo", raw$manifest$delivery_id, "manifest.json", sep = "/")
  if (!rf_store_has(store, archive_key)) return(list(status = "bloqueado",
    reason = "entrega_archivada_ausente"))
  archive <- rf_store_json(store, archive_key)
  if (!rf_store_has(store, "modelos/com/current.json")) {
    return(list(status = "bloqueado", reason = "modelo_com_activo_ausente"))
  }
  active <- rf_read_active_com_model(store, file.path(cache, "modelo"))
  checkpoint <- rf_processed_checkpoint(store, processed,
    file.path(cache, "derivados"))
  scoring <- rf_scoring_current(store)
  rf_com_scoring_preflight_plan(processed, checkpoint, raw, archive, active,
    scoring, bootstrap_day)
}
