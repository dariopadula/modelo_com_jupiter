# Reconstruye una publicacion historica extendiendo una semilla ya validada.
# Los modelos se aplican por bloque; solo la validacion liviana revisa cada dia.

rf_historic_feature_records <- function(processed, from, through, columns) {
  from <- as.Date(from)
  through <- as.Date(through)
  months <- unique(format(seq(from, through, by = "day"), "%Y%m"))
  records <- rf_processed_records(processed$manifest$partitions)
  records <- Filter(function(record) {
    identical(as.character(record$table), "features") &&
      as.character(record$anio_mes) %in% months
  }, records)
  record_months <- vapply(records, function(record) {
    as.character(record$anio_mes)
  }, character(1))
  if (!setequal(record_months, months) || anyDuplicated(record_months)) {
    stop("Particiones de features incompletas para el bloque historico")
  }
  for (record in records) {
    missing <- setdiff(columns, as.character(record$columns))
    if (length(missing)) {
      stop("Features historicas incompletas: ", paste(missing, collapse = ", "))
    }
  }
  records[order(record_months)]
}

rf_read_historic_features <- function(store, processed, from, through,
    columns, cache) {
  records <- rf_historic_feature_records(processed, from, through, columns)
  parts <- lapply(records, function(record) {
    path <- rf_processed_download(store, record, cache)
    data <- data.table::as.data.table(arrow::read_parquet(path,
      col_select = tidyselect::all_of(columns)))
    data[, dia := data.table::as.IDate(dia)]
    data[
      dia >= data.table::as.IDate(from) &
        dia <= data.table::as.IDate(through)
    ]
  })
  result <- data.table::rbindlist(parts, use.names = TRUE, fill = FALSE)
  if (!nrow(result) || anyDuplicated(result[, .(cluster_id, dia)])) {
    stop("Bloque de features vacio o con claves duplicadas")
  }
  data.table::setorder(result, dia, cluster_id)
  result
}

# Reconstruye D-2 una sola vez y puntua todo el bloque con una matriz.
rf_score_com_processed_block <- function(features, model, from, through) {
  features <- data.table::copy(data.table::as.data.table(features))
  if (!identical(model$rezago_reclamos_dias, 2L) ||
      any(features$version_cluster != model$version_cluster) ||
      anyDuplicated(features[, .(cluster_id, dia)])) {
    stop("Bloque COM incompatible con el modelo activo")
  }
  prepared <- aplicar_rezago_historia_reclamos(features,
    model$rezago_reclamos_dias)
  prepared <- prepared[
    dia >= data.table::as.IDate(from) &
      dia <= data.table::as.IDate(through)
  ]
  prepared <- agregar_features_logistico_reducido(prepared)
  matrix <- preparar_matriz(prepared, model$features_modelo,
    prep = model$prep)$x
  design <- cbind(intercept = 1, matrix)
  if (ncol(design) != length(model$coeficientes_prediccion)) {
    stop("Matriz COM historica incompatible")
  }
  model_version <- if (is.null(model$model_version)) {
    "logistico_reducido_d2"
  } else {
    model$model_version
  }
  scored <- data.table::data.table(
    cluster_id = as.character(prepared$cluster_id),
    dia_objetivo = as.Date(prepared$dia),
    modelo_id = "com_reclamo",
    version_modelo = model_version,
    version_cluster = as.character(model$version_cluster),
    pred_prob = as.numeric(stats::plogis(
      design %*% model$coeficientes_prediccion
    )),
    target_app = "reclamo_com",
    n_contenedores_activos = as.integer(prepared$n_contenedores_activos),
    tuvo_reclamo_observado = as.integer(prepared$tuvo_reclamo),
    n_reclamos_observado = as.integer(prepared$n_reclamos)
  )
  data.table::setorder(scored, dia_objetivo, -pred_prob, cluster_id)
  scored[, ranking_dia := seq_len(.N), by = dia_objetivo]
  scored[, percentil_riesgo := ranking_dia / .N, by = dia_objetivo]
  scored[, timestamp_ejecucion := Sys.time()]
  scored[, estado_prediccion := "generada"]
  scored[]
}

rf_historic_com_feature_columns <- function(model) {
  rf_com_incremental_feature_columns(model)
}

# Puntua todo el bloque ZL con una sola llamada al booster.
rf_score_zl_processed_block <- function(features, model) {
  features <- data.table::as.data.table(features)
  required <- c("cluster_id", "dia", "version_cluster",
    model$features_numericas)
  if (length(setdiff(required, names(features))) ||
      any(features$version_cluster != model$version_cluster) ||
      anyDuplicated(features[, .(cluster_id, dia)])) {
    stop("Bloque ZL incompatible con el modelo activo")
  }
  scenario <- model$random_dia_estratificado_mes
  prepared <- rf_prepare_zl_matrix(features, model$features_numericas,
    model$features_categoricas, prep = scenario$prep)
  booster <- xgboost::xgb.Booster.complete(scenario$fit)
  probabilities <- as.numeric(stats::predict(booster,
    xgboost::xgb.DMatrix(prepared$x)))
  scored <- data.table::data.table(
    cluster_id = as.character(features$cluster_id),
    dia_objetivo = as.Date(features$dia),
    modelo_id = "zl_problema",
    version_modelo =
      "xgboost_operativo_segmento_random_dia_estratificado_mes",
    version_cluster = as.character(features$version_cluster),
    pred_prob = probabilities,
    target_app = "problema_zl",
    target_app_label = "Problema observado ZL"
  )
  data.table::setorder(scored, dia_objetivo, -pred_prob, cluster_id)
  scored[, ranking_dia := seq_len(.N), by = dia_objetivo]
  scored[, percentil_riesgo := ranking_dia / .N, by = dia_objetivo]
  scored[, `:=`(
    timestamp_ejecucion = Sys.time(),
    estado_prediccion = "generada",
    hay_zl_visita_efectiva = NA_integer_,
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_,
    estado_observacion_zl = "pendiente"
  )]
  scored[]
}

rf_prepare_app_score_block <- function(com, zl, state_closed_through) {
  com <- data.table::copy(data.table::as.data.table(com))
  zl <- data.table::copy(data.table::as.data.table(zl))
  com_days <- sort(unique(as.Date(com$dia_objetivo)))
  zl_days <- sort(unique(as.Date(zl$dia_objetivo)))
  if (!nrow(com) || !nrow(zl) || !identical(com_days, zl_days)) {
    stop("COM y ZL no cubren los mismos dias del bloque")
  }
  com[, estado_periodo_app := data.table::fifelse(
    dia_objetivo <= as.Date(state_closed_through),
    "historico_cerrado", "validacion_actualizacion"
  )]
  com[, estado_observacion := data.table::fifelse(
    estado_periodo_app == "historico_cerrado", "cerrado", "pendiente_validacion"
  )]
  com[estado_observacion != "cerrado", `:=`(
    tuvo_reclamo_observado = NA_integer_,
    n_reclamos_observado = NA_integer_
  )]
  com[, `:=`(
    hay_zl_visita_efectiva = NA_integer_,
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_,
    estado_observacion_zl = "no_aplica"
  )]

  exposure <- com[, .(cluster_id, dia_objetivo, n_contenedores_activos)]
  zl[exposure, on = c("cluster_id", "dia_objetivo"),
    n_contenedores_activos := i.n_contenedores_activos]
  if (anyNA(zl$n_contenedores_activos)) {
    stop("COM no cubre todos los clusters ZL del bloque")
  }
  zl[, estado_periodo_app := data.table::fifelse(
    dia_objetivo <= as.Date(state_closed_through),
    "historico_cerrado", "validacion_actualizacion"
  )]
  zl[, `:=`(
    estado_observacion = "pendiente_validacion",
    tuvo_reclamo_observado = NA_integer_,
    n_reclamos_observado = NA_integer_
  )]
  data.table::rbindlist(list(com, zl), use.names = TRUE, fill = TRUE)
}

rf_copy_publication_tree <- function(source, destination) {
  source <- normalizePath(source, winslash = "/", mustWork = TRUE)
  files <- list.files(source, recursive = TRUE, full.names = TRUE,
    all.files = TRUE, include.dirs = FALSE)
  relative <- substring(gsub("\\\\", "/", files), nchar(source) + 2L)
  targets <- file.path(destination, relative)
  invisible(lapply(unique(dirname(targets)), dir.create,
    recursive = TRUE, showWarnings = FALSE))
  copied <- file.copy(files, targets, overwrite = FALSE)
  if (length(copied) != length(files) || any(!copied)) {
    stop("No se pudo copiar la publicacion semilla")
  }
  invisible(destination)
}

rf_validate_app_score_block <- function(scores_path, days, master) {
  dataset <- arrow::open_dataset(scores_path,
    partitioning = arrow::hive_partition(
      dia_objetivo = arrow::date32(), modelo_id = arrow::utf8()
    ))
  for (day_text in as.character(days)) {
    day <- as.Date(day_text)
    scores <- data.table::as.data.table(dplyr::collect(
      dplyr::filter(dataset, dia_objetivo == !!day)
    ))
    rf_validate_app_day(scores, master)
  }
  invisible(TRUE)
}

# Extiende la semilla sin releer ni recalcular sus dias ya validados.
rf_extend_app_publication <- function(seed, scores_path, series, master,
    shape_path, output, provenance, label) {
  if (file.exists(output) || dir.exists(output)) {
    stop("El destino historico ya existe")
  }
  seed <- normalizePath(seed, winslash = "/", mustWork = TRUE)
  seed_manifest <- readRDS(file.path(seed, "publicacion.rds"))
  if (!identical(seed_manifest$status, "ready")) {
    stop("La publicacion semilla no esta ready")
  }
  master <- data.table::as.data.table(master)
  dataset <- arrow::open_dataset(scores_path,
    partitioning = arrow::hive_partition(
      dia_objetivo = arrow::date32(), modelo_id = arrow::utf8()
    ))
  new_days <- sort(as.Date(dplyr::collect(
    dplyr::distinct(dataset, dia_objetivo)
  )$dia_objetivo))
  seed_days <- sort(as.Date(unlist(seed_manifest$dates)))
  expected_days <- if (length(new_days)) {
    seq(min(new_days), max(new_days), by = "day")
  } else {
    as.Date(character())
  }
  if (!length(new_days) || min(new_days) != max(seed_days) + 1L ||
      length(new_days) != length(expected_days) ||
      any(new_days != expected_days)) {
    stop("El bloque historico no continua la semilla sin huecos")
  }
  rf_validate_app_score_block(scores_path, new_days, master)

  staging_root <- tempfile("publicacion_historica_")
  dir.create(staging_root)
  on.exit(unlink(staging_root, recursive = TRUE), add = TRUE)
  staged <- file.path(staging_root, "publicacion")
  rf_copy_publication_tree(seed, staged)
  rf_copy_publication_tree(scores_path,
    file.path(staged, "historico/detalle_cluster_dia"))

  latest <- data.table::as.data.table(dplyr::collect(
    dplyr::filter(dataset, dia_objetivo == !!max(new_days))
  ))
  operational <- file.path(staged,
    "operacional/predicciones_operativas_cluster_dia")
  unlink(operational, recursive = TRUE)
  arrow::write_dataset(latest, operational, format = "parquet",
    partitioning = "modelo_id", compression = "zstd")

  seed_series <- data.table::as.data.table(dplyr::collect(
    arrow::open_dataset(file.path(seed, "historico/serie_historica_com"))
  ))
  if ("anio_mes" %in% names(seed_series)) seed_series[, anio_mes := NULL]
  seed_series[, dia_objetivo := as.Date(dia_objetivo)]
  series <- data.table::copy(data.table::as.data.table(series))
  series[, dia_objetivo := as.Date(dia_objetivo)]
  series <- data.table::rbindlist(list(seed_series, series),
    use.names = TRUE, fill = FALSE)
  keys <- c("dia_objetivo", "nivel_territorial", "territorio_id", "escenario")
  if (anyDuplicated(series, by = keys)) {
    stop("Serie historica duplicada al extender la semilla")
  }
  series_path <- file.path(staged, "historico/serie_historica_com")
  unlink(series_path, recursive = TRUE)
  series[, anio_mes := format(dia_objetivo, "%Y-%m")]
  arrow::write_dataset(series, series_path, format = "parquet",
    partitioning = "anio_mes", compression = "zstd")

  master_path <- file.path(staged, "referencia/maestro_clusters")
  unlink(master_path, recursive = TRUE)
  arrow::write_dataset(master, master_path, format = "parquet",
    compression = "zstd")
  copied_shape <- file.copy(shape_path,
    file.path(staged, "referencia/barrios_mvd_23_pg.gpkg"),
    overwrite = TRUE)
  if (!isTRUE(copied_shape)) stop("No se pudo actualizar el mapa historico")

  new_rows <- dplyr::collect(dplyr::summarise(dataset, n = dplyr::n()))$n
  manifest <- list(
    publication_id = basename(normalizePath(staged, winslash = "/")),
    status = "ready",
    operational_day = as.character(max(new_days)),
    dates = as.character(c(seed_days, new_days)),
    detail_rows = as.numeric(seed_manifest$detail_rows) + as.numeric(new_rows),
    provenance = provenance,
    label = label
  )
  saveRDS(manifest, file.path(staged, "publicacion.rds"))
  dir.create(dirname(output), recursive = TRUE, showWarnings = FALSE)
  if (!file.rename(staged, output)) {
    stop("No se pudo mover la publicacion historica validada")
  }
  manifest
}

rf_historic_app_preflight <- function(store, seed, through, cache) {
  through <- as.Date(through)
  seed_manifest <- readRDS(file.path(seed, "publicacion.rds"))
  seed_through <- as.Date(seed_manifest$operational_day)
  if (!identical(seed_manifest$status, "ready") || is.na(seed_through) ||
      through <= seed_through) {
    stop("Semilla o rango historico invalido")
  }
  endpoint <- rf_app_publication_preflight(store,
    file.path(cache, "endpoint"), through)
  if (!identical(endpoint$status, "listo")) {
    stop("Corte final de la app bloqueado: ", endpoint$reason)
  }
  com_model <- rf_read_active_com_model(store, file.path(cache, "modelo_com"))
  zl_model <- rf_read_active_zl_model(store, file.path(cache, "modelo_zl"))
  aggregate_model <- rf_read_active_aggregate_model(store,
    file.path(cache, "modelo_agregado"))
  zl_references <- rf_read_zl_references(store,
    file.path(cache, "referencias_zl"))
  aggregate_references <- rf_read_aggregate_references(store,
    file.path(cache, "referencias_agregado"))
  from <- seed_through + 1L
  if (from <= as.Date(aggregate_model$bundle$a0_trained_until)) {
    stop("La semilla invade el periodo que requiere margenes A0 OOF")
  }
  seed_master <- data.table::as.data.table(dplyr::collect(
    arrow::open_dataset(file.path(seed, "referencia/maestro_clusters"))
  ))
  if (data.table::uniqueN(seed_master$version_cluster) != 1L ||
      unique(as.character(seed_master$version_cluster)) !=
        endpoint$cluster_version) {
    stop("La semilla y el corte final usan referencias espaciales distintas")
  }
  list(from = from, through = through, endpoint = endpoint,
    processed = endpoint$com$manifest$processed_version_id,
    com_model = com_model, zl_model = zl_model,
    aggregate_model = aggregate_model,
    zl_references = zl_references,
    aggregate_references = aggregate_references)
}

# Compara el extremo del bloque contra los scores diarios ya activos.
rf_compare_historic_endpoint <- function(store, plan, com_block, zl_block,
    cache) {
  day <- plan$through
  com_block <- data.table::as.data.table(com_block)[
    dia_objetivo == as.Date(day)
  ]
  com_active <- rf_read_com_scoring_snapshot(store, plan$endpoint$com,
    file.path(cache, "activo_com"))$predictions
  com_active <- data.table::as.data.table(com_active)[
    dia_objetivo == as.Date(day)
  ]
  data.table::setorder(com_block, cluster_id)
  data.table::setorder(com_active, cluster_id)
  if (!identical(com_block$cluster_id, as.character(com_active$cluster_id)) ||
      !identical(com_block$ranking_dia, as.integer(com_active$ranking_dia)) ||
      max(abs(com_block$pred_prob - com_active$pred_prob)) > 1e-12) {
    stop("El scoring COM por bloque no reproduce el corte activo")
  }

  zl_block <- data.table::as.data.table(zl_block)[
    dia_objetivo == as.Date(day)
  ]
  zl_artifact <- rf_read_app_parquet(store,
    plan$endpoint$zl$manifest$predictions, file.path(cache, "activo_zl"))
  zl_active <- data.table::as.data.table(arrow::read_parquet(zl_artifact$path))
  data.table::setorder(zl_block, cluster_id)
  data.table::setorder(zl_active, cluster_id)
  if (!identical(zl_block$cluster_id, as.character(zl_active$cluster_id)) ||
      !identical(zl_block$ranking_dia, as.integer(zl_active$ranking_dia)) ||
      max(abs(zl_block$pred_prob - zl_active$pred_prob)) > 1e-12) {
    stop("El scoring ZL por bloque no reproduce el corte activo")
  }
  invisible(TRUE)
}

# Ejecuta solo el corte final para validar el camino antes de una corrida larga.
rf_validate_historic_endpoint <- function(store, processed, plan, cache) {
  day <- plan$through
  com_features <- rf_read_com_incremental_features(store, processed, day,
    plan$com_model$bundle, file.path(cache, "features_com"))
  com_block <- rf_score_com_processed_block(com_features,
    plan$com_model$bundle, day, day)
  zl_source <- rf_read_zl_day_features(store, processed, day,
    plan$zl_model$bundle, file.path(cache, "features_zl"))
  zl_features <- rf_prepare_zl_features(zl_source,
    plan$zl_references$segment, plan$zl_references$holidays,
    plan$zl_model$bundle$features_numericas)
  zl_block <- rf_score_zl_processed_block(zl_features,
    plan$zl_model$bundle)
  rf_compare_historic_endpoint(store, plan, com_block, zl_block,
    file.path(cache, "comparacion"))
}

rf_compare_historic_aggregate_endpoint <- function(store, plan, aggregate,
    cache) {
  active_outputs <- plan$endpoint$aggregate$manifest$outputs
  for (name in c("barrio", "montevideo")) {
    artifact <- rf_read_app_parquet(store, active_outputs[[name]],
      file.path(cache, name))
    active <- data.table::as.data.table(arrow::read_parquet(artifact$path))
    block <- data.table::copy(data.table::as.data.table(aggregate[[name]]))[
      dia_objetivo == data.table::as.IDate(plan$through)
    ]
    keys <- if (name == "barrio") c("dia_objetivo", "barrio") else
      "dia_objetivo"
    data.table::setorderv(active, keys)
    data.table::setorderv(block, keys)
    difference <- max(abs(active$predicho - block$predicho))
    if (nrow(active) != nrow(block) || difference > 1e-6 ||
        !identical(as.character(active$dia_objetivo),
          as.character(block$dia_objetivo))) {
      stop("El scoring agregado por bloque no reproduce el corte activo: ",
        name, " diff=", format(difference, scientific = TRUE))
    }
    if (name == "barrio" &&
        !identical(as.character(active$barrio), as.character(block$barrio))) {
      stop("Barrios distintos en el extremo del bloque agregado")
    }
  }
  invisible(TRUE)
}

# Reproduce en bloque la elegibilidad que el scoring diario evalua dentro de
# sus 130 dias de contexto. No recalcula una corrida completa por fecha.
rf_historic_aggregate_anchor <- function(features, geography, from, through,
    context_days = 130L) {
  data <- data.table::copy(data.table::as.data.table(features))
  geo <- data.table::copy(data.table::as.data.table(geography))
  data[, `:=`(
    version_cluster = as.character(version_cluster),
    cluster_id = as.character(cluster_id),
    dia = data.table::as.IDate(dia)
  )]
  geo[, `:=`(
    version_cluster = as.character(version_cluster),
    cluster_id = as.character(cluster_id)
  )]
  data <- geo[, .(version_cluster, cluster_id, barrio, segmento)][
    data, on = c("version_cluster", "cluster_id")
  ]
  data[, `:=`(
    barrio = as.character(barrio),
    segmento = as.character(segmento)
  )]
  data[is.na(barrio) | !nzchar(barrio), barrio := "SIN_BARRIO"]
  data[is.na(segmento) | !nzchar(segmento), segmento := "SIN_SEGMENTO"]
  data.table::setorder(data, cluster_id, dia)
  data[, observaciones_contexto := {
    days <- as.integer(dia)
    seq_along(days) - findInterval(days - as.integer(context_days) - 1L,
      days)
  }, by = cluster_id]
  data[, h_exceso := pmin(pmax(mean_ratio_tiempo_periodo_pred - 1, 0), 3)]
  data <- data[
    dia >= data.table::as.IDate(from) &
      dia <= data.table::as.IDate(through) &
      observaciones_contexto >= 92L & is.finite(h_exceso)
  ]
  anchor <- data[, .(
    valid = all(is.finite(c(
      mean(mean_tiempo_desde_ultimo_levante_pred, na.rm = TRUE),
      mean(mean_levante_periodo, na.rm = TRUE),
      mean(mean_ratio_tiempo_periodo_pred, na.rm = TRUE)
    )))
  ), by = .(dia_objetivo = dia, barrio, segmento)]
  anchor[valid == TRUE, .(dia_objetivo, barrio, segmento)]
}

rf_build_historic_app_publication <- function(store, seed, through, output,
    cache) {
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  plan <- rf_historic_app_preflight(store, seed, through,
    file.path(cache, "preflight"))
  processed <- rf_processed_current(store)
  if (!identical(processed$manifest$version_id, plan$processed)) {
    stop("Los derivados cambiaron despues del preflight historico")
  }
  scores_path <- file.path(cache, "scores_bloque")

  com_features <- rf_read_com_incremental_features(store, processed,
    plan$through, plan$com_model$bundle, file.path(cache, "features_com"))
  com <- rf_score_com_processed_block(com_features, plan$com_model$bundle,
    plan$from, plan$through)
  rm(com_features)
  gc(FALSE)

  zl_columns <- rf_zl_source_feature_columns(plan$zl_model$bundle)
  zl_source <- rf_read_historic_features(store, processed,
    plan$from, plan$through, zl_columns, file.path(cache, "features_zl"))
  zl_source <- zl_source[cluster_existente_dia == TRUE]
  zl_source[, anio_mes := as.integer(format(dia, "%Y%m"))]
  zl_features <- rf_prepare_zl_features(zl_source,
    plan$zl_references$segment, plan$zl_references$holidays,
    plan$zl_model$bundle$features_numericas)
  rm(zl_source)
  zl <- rf_score_zl_processed_block(zl_features, plan$zl_model$bundle)
  rm(zl_features)
  gc(FALSE)

  rf_compare_historic_endpoint(store, plan, com, zl,
    file.path(cache, "equivalencia_endpoint"))

  closed_through <- as.Date(plan$endpoint$com$manifest$state_closed_through)
  observations_zl <- rf_read_zl_observations(store,
    plan$from, plan$through, file.path(cache, "observados_zl"))
  zl_closed_through <- if (is.null(plan$endpoint$observations_zl)) {
    as.Date(NA)
  } else {
    as.Date(plan$endpoint$observations_zl$manifest$closed_through)
  }
  scores <- rf_prepare_app_score_block(com, zl, closed_through)
  zl_rows <- scores$modelo_id == "zl_problema"
  scores[zl_rows] <- rf_apply_zl_observations(scores[zl_rows],
    observations_zl, zl_closed_through)
  rm(com, zl)
  arrow::write_dataset(scores, scores_path, format = "parquet",
    partitioning = c("dia_objetivo", "modelo_id"), compression = "zstd")
  rm(scores)
  gc(FALSE)

  aggregate_columns <- rf_aggregate_source_columns()
  aggregate_context <- rf_read_historic_features(store, processed,
    plan$from - 130L, plan$through, aggregate_columns,
    file.path(cache, "features_agregado"))
  aggregate_context <- aggregate_context[cluster_existente_dia == TRUE]
  aggregate_context[
    dia > data.table::as.IDate(closed_through),
    tuvo_reclamo := NA_integer_
  ]
  calendar <- list(train = integer(), valid = integer(), test = integer())
  prepared <- rf_build_aggregate(aggregate_context,
    plan$aggregate_references$geography, calendar,
    plan$aggregate_references$holidays, include_outside_split = TRUE,
    context_days = 130L)
  operational_anchor <- rf_historic_aggregate_anchor(
    aggregate_context, plan$aggregate_references$geography,
    plan$from, plan$through
  )
  aggregate_base <- prepared$p3_base[
    dia_objetivo >= data.table::as.IDate(plan$from) &
      dia_objetivo <= data.table::as.IDate(plan$through)
  ]
  aggregate_base <- aggregate_base[operational_anchor,
    on = c("dia_objetivo", "barrio", "segmento"), nomatch = 0]
  aggregate <- rf_score_aggregate(aggregate_base,
    plan$aggregate_model$bundle)
  rf_compare_historic_aggregate_endpoint(store, plan, aggregate,
    file.path(cache, "equivalencia_agregado"))
  series <- rf_prepare_app_series(aggregate$barrio, aggregate$montevideo)
  rm(aggregate_context, prepared, aggregate_base, aggregate)
  gc(FALSE)

  endpoint_provenance <- rf_pipeline_provenance(plan$endpoint)
  provenance <- c(endpoint_provenance, list(
    seed_publication_id = readRDS(file.path(seed, "publicacion.rds"))$publication_id,
    block_from = as.character(plan$from),
    block_through = as.character(plan$through),
    scoring_mode = "bloque"
  ))
  rf_extend_app_publication(seed, scores_path, series,
    plan$endpoint$references$master,
    plan$endpoint$references$shape_path, output, provenance,
    paste("Publicacion historica hasta", as.character(plan$through)))
}
