# Ensambla COM, ZL y A0/P3 activos en productos R08 listos para publicar.

rf_manifest_records <- function(value) {
  if (is.data.frame(value)) {
    return(lapply(seq_len(nrow(value)), function(index) as.list(value[index, ])))
  }
  value
}

rf_manifest_record <- function(value, field, expected) {
  records <- rf_manifest_records(value)
  matches <- Filter(function(record) {
    identical(as.character(record[[field]]), expected)
  }, records)
  if (length(matches) != 1L) {
    stop("Artefacto ausente o ambiguo: ", expected)
  }
  matches[[1L]]
}

rf_app_publication_preflight <- function(store, cache, day) {
  day <- as.Date(day)
  if (length(day) != 1L || is.na(day)) stop("Dia de publicacion invalido")
  com <- rf_scoring_current(store)
  zl <- rf_zl_scoring_current(store)
  aggregate <- rf_aggregate_scoring_current(store)
  if (is.null(com) || is.null(zl) || is.null(aggregate)) {
    return(list(status = "bloqueado", reason = "scoring_activo_incompleto"))
  }
  if (!rf_store_has(store, "referencias/app/current.json")) {
    return(list(status = "bloqueado", reason = "referencias_app_ausentes"))
  }
  references <- rf_read_app_references(store, file.path(cache, "referencias"))
  processed_current <- rf_processed_current(store)
  if (is.null(processed_current)) {
    return(list(status = "bloqueado", reason = "derivados_ausentes"))
  }
  manifests <- list(com = com$manifest, zl = zl$manifest,
    aggregate = aggregate$manifest)
  days <- vapply(manifests, function(manifest) manifest$state_day, character(1))
  processed <- vapply(manifests, function(manifest) {
    manifest$processed_version_id
  }, character(1))
  clusters <- vapply(manifests, function(manifest) {
    manifest$cluster_version
  }, character(1))
  if (any(as.Date(days) != day) || data.table::uniqueN(processed) != 1L ||
      data.table::uniqueN(clusters) != 1L ||
      any(clusters != references$manifest$cluster_version)) {
    stop("COM, ZL, agregado y referencias no forman un corte coherente")
  }
  if (!identical(processed_current$manifest$version_id,
      unname(unique(processed)))) {
    stop("La publicacion no coincide con los derivados activos")
  }
  list(status = "listo", day = day, com = com, zl = zl,
    aggregate = aggregate, references = references,
    processed = processed_current,
    observations_zl = rf_zl_observations_current(store),
    processed_version_id = unname(unique(processed)),
    cluster_version = unname(unique(clusters)))
}

# Completa etiquetas ZL solo en dias cerrados. Sin visita conserva target NA.
rf_apply_zl_observations <- function(zl, observations, closed_through) {
  zl <- data.table::copy(data.table::as.data.table(zl))
  observations <- data.table::copy(data.table::as.data.table(observations))
  zl[, dia_objetivo := as.Date(dia_objetivo)]
  closed_through <- as.Date(closed_through)

  closed <- if (length(closed_through) == 1L && !is.na(closed_through)) {
    zl$dia_objetivo <= closed_through
  } else {
    rep(FALSE, nrow(zl))
  }
  zl[, `:=`(
    hay_zl_visita_efectiva = data.table::fifelse(closed, 0L, NA_integer_),
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = data.table::fifelse(closed, 0L, NA_integer_),
    estado_observacion_zl = data.table::fifelse(
      closed, "no_observado", "pendiente"
    )
  )]
  if (!nrow(observations)) return(zl[])

  observations[, `:=`(
    cluster_id = as.character(cluster_id),
    dia_objetivo = as.Date(dia)
  )]
  if (!length(closed_through) || is.na(closed_through) ||
      any(observations$dia_objetivo > closed_through)) {
    stop("Hay observados ZL posteriores al cierre declarado")
  }
  # El universo observado puede ser mayor que el puntuable: el modelo ZL solo
  # publica clusters con features elegibles. Enriquecer la interseccion sin
  # inventar scores para el resto.
  observations <- observations[
    zl[, .(cluster_id, dia_objetivo)],
    on = c("cluster_id", "dia_objetivo"), nomatch = 0L
  ]
  if (!nrow(observations)) return(zl[])

  zl[observations, on = c("cluster_id", "dia_objetivo"), `:=`(
    hay_zl_visita_efectiva = 1L,
    problema_zl_observado = as.integer(i.hay_zl_problema_comparable),
    n_zl_problema_comparable = as.integer(i.n_zl_problema_comparable),
    estado_observacion_zl = "observado"
  )]
  zl[]
}

rf_read_app_parquet <- function(store, record, cache, extension = ".parquet") {
  rf_fields(record, c("object_key", "sha256", "row_count"), "Artefacto app")
  path <- rf_download_model_artifact(store, record$object_key, record$sha256,
    cache, extension)
  list(path = path, row_count = as.integer(record$row_count))
}

rf_read_active_app_sources <- function(store, plan, cache) {
  com_record <- rf_manifest_record(plan$com$manifest$artifacts,
    "table", "predictions")
  com_artifact <- rf_read_app_parquet(store, com_record,
    file.path(cache, "com"))
  com <- arrow::open_dataset(com_artifact$path, format = "parquet") |>
    dplyr::filter(dia_objetivo == !!plan$day) |>
    dplyr::collect() |>
    data.table::as.data.table()

  zl_artifact <- rf_read_app_parquet(store, plan$zl$manifest$predictions,
    file.path(cache, "zl"))
  zl <- data.table::as.data.table(arrow::read_parquet(zl_artifact$path))
  aggregate_outputs <- plan$aggregate$manifest$outputs
  barrio_artifact <- rf_read_app_parquet(store, aggregate_outputs$barrio,
    file.path(cache, "aggregate_barrio"))
  city_artifact <- rf_read_app_parquet(store, aggregate_outputs$montevideo,
    file.path(cache, "aggregate_city"))
  barrio <- data.table::as.data.table(arrow::read_parquet(barrio_artifact$path))
  city <- data.table::as.data.table(arrow::read_parquet(city_artifact$path))

  if (!nrow(com) || nrow(zl) != zl_artifact$row_count ||
      nrow(barrio) != barrio_artifact$row_count ||
      nrow(city) != city_artifact$row_count) {
    stop("Conteos de fuentes app incompatibles")
  }
  list(com = com, zl = zl, barrio = barrio, city = city)
}

rf_prepare_app_scores <- function(com, zl, state_closed_through) {
  com <- data.table::copy(data.table::as.data.table(com))
  zl <- data.table::copy(data.table::as.data.table(zl))
  if (!nrow(com) || !nrow(zl) ||
      data.table::uniqueN(com$dia_objetivo) != 1L ||
      data.table::uniqueN(zl$dia_objetivo) != 1L ||
      !identical(as.Date(unique(com$dia_objetivo)),
        as.Date(unique(zl$dia_objetivo)))) {
    stop("Scores COM/ZL no corresponden al mismo dia")
  }
  day <- as.Date(unique(com$dia_objetivo))
  period_status <- if (day <= as.Date(state_closed_through)) {
    "historico_cerrado"
  } else {
    "validacion_actualizacion"
  }
  observation_status <- if (period_status == "historico_cerrado") {
    "cerrado"
  } else {
    "pendiente_validacion"
  }
  com[, `:=`(
    estado_prediccion = "generada",
    estado_periodo_app = period_status,
    estado_observacion = observation_status,
    hay_zl_visita_efectiva = NA_integer_,
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_,
    estado_observacion_zl = "no_aplica"
  )]
  exposure <- com[, .(cluster_id, n_contenedores_activos)]
  zl[exposure, on = "cluster_id",
    n_contenedores_activos := i.n_contenedores_activos]
  if (anyNA(zl$n_contenedores_activos)) {
    stop("COM no cubre todos los clusters puntuados por ZL")
  }
  zl[, `:=`(
    estado_periodo_app = period_status,
    estado_observacion = observation_status,
    tuvo_reclamo_observado = NA_integer_,
    n_reclamos_observado = NA_integer_
  )]
  data.table::rbindlist(list(com, zl), use.names = TRUE, fill = TRUE)
}

rf_prepare_app_series <- function(barrio, city) {
  barrio <- data.table::copy(data.table::as.data.table(barrio))
  city <- data.table::copy(data.table::as.data.table(city))
  barrio[, `:=`(nivel_territorial = "barrio",
    territorio_id = as.character(barrio),
    territorio_nombre = as.character(barrio))]
  city[, `:=`(nivel_territorial = "montevideo",
    territorio_id = "montevideo", territorio_nombre = "Montevideo")]
  series <- data.table::rbindlist(list(barrio, city), use.names = TRUE,
    fill = TRUE)
  series[, `:=`(
    clusters_estimados = as.numeric(predicho),
    clusters_observados = as.numeric(observado),
    clusters_evaluados = as.numeric(n_clusters),
    estado_observacion = data.table::fifelse(is.na(observado),
      "pendiente_validacion", "cerrado")
  )]
  required <- c("dia_objetivo", "nivel_territorial", "territorio_id",
    "territorio_nombre", "clusters_estimados", "clusters_observados",
    "clusters_evaluados", "escenario", "split_modelo", "estado_observacion")
  series[, ..required]
}

rf_build_active_app_publication <- function(store, day, output, cache) {
  if (file.exists(output) || dir.exists(output)) {
    stop("El destino de publicacion ya existe")
  }
  plan <- rf_app_publication_preflight(store, file.path(cache, "preflight"), day)
  if (!identical(plan$status, "listo")) {
    stop("Publicacion app bloqueada: ", plan$reason)
  }
  sources <- rf_read_active_app_sources(store, plan,
    file.path(cache, "fuentes"))
  observations_zl <- rf_read_zl_observations(store,
    plan$day, plan$day, file.path(cache, "observados_zl"))
  zl_closed_through <- if (is.null(plan$observations_zl)) {
    as.Date(NA)
  } else {
    as.Date(plan$observations_zl$manifest$closed_through)
  }
  scores <- rf_prepare_app_scores(sources$com, sources$zl,
    plan$com$manifest$state_closed_through)
  zl_rows <- scores$modelo_id == "zl_problema"
  scores[zl_rows] <- rf_apply_zl_observations(scores[zl_rows],
    observations_zl, zl_closed_through)
  series <- rf_prepare_app_series(sources$barrio, sources$city)

  staging_root <- tempfile("publicacion_app_", tmpdir = cache)
  dir.create(staging_root, recursive = TRUE)
  on.exit(unlink(staging_root, recursive = TRUE), add = TRUE)
  scores_path <- file.path(staging_root, "scores")
  arrow::write_dataset(scores, scores_path, format = "parquet",
    partitioning = c("dia_objetivo", "modelo_id"), compression = "zstd")
  package <- list(scores_path = scores_path, series = series,
    master = plan$references$master,
    shape_path = plan$references$shape_path,
    days_validation = as.character(plan$day),
    provenance = list(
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
    ),
    label = paste("Publicacion operativa", as.character(plan$day)))
  staged_output <- file.path(staging_root, "publicacion")
  manifest <- rf_build_app_products(package, staged_output)
  dir.create(dirname(output), recursive = TRUE, showWarnings = FALSE)
  if (!file.rename(staged_output, output)) {
    stop("No se pudo mover la publicacion validada al destino final")
  }
  manifest
}
