# Crea una publicacion nueva completando observados ZL sobre scores congelados.
# No aplica modelos ni modifica la publicacion activa en sitio.

rf_app_partition_path <- function(root, day, model_id, operational = FALSE) {
  if (isTRUE(operational)) {
    return(file.path(root,
      "operacional/predicciones_operativas_cluster_dia",
      paste0("modelo_id=", model_id)))
  }
  file.path(root, "historico/detalle_cluster_dia",
    paste0("dia_objetivo=", as.character(as.Date(day))),
    paste0("modelo_id=", model_id))
}

rf_read_app_partition <- function(path, day, model_id) {
  files <- list.files(path, pattern = "\\.parquet$", full.names = TRUE)
  if (!length(files)) stop("Particion app ausente: ", path)
  data <- data.table::rbindlist(lapply(files, function(file) {
    data.table::as.data.table(arrow::read_parquet(file))
  }), use.names = TRUE, fill = FALSE)
  data[, `:=`(
    dia_objetivo = as.Date(day),
    modelo_id = as.character(model_id)
  )]
  data
}

rf_write_app_partition <- function(data, path, partition_columns) {
  data <- data.table::copy(data.table::as.data.table(data))
  keep <- setdiff(names(data), partition_columns)
  temporary <- paste0(path, "_nuevo")
  if (dir.exists(temporary)) unlink(temporary, recursive = TRUE)
  dir.create(temporary, recursive = TRUE)
  arrow::write_parquet(data[, ..keep],
    file.path(temporary, "part-00000.parquet"), compression = "zstd")
  if (dir.exists(path)) unlink(path, recursive = TRUE)
  if (!file.rename(temporary, path)) {
    stop("No se pudo reemplazar la particion ZL en staging")
  }
  invisible(path)
}

rf_assert_frozen_zl_scores <- function(before, after) {
  columns <- c("cluster_id", "dia_objetivo", "modelo_id",
    "version_modelo", "version_cluster", "pred_prob", "ranking_dia",
    "percentil_riesgo", "estado_prediccion", "timestamp_ejecucion")
  if (!identical(before[, ..columns], after[, ..columns])) {
    stop("Completar observados altero scores ZL congelados")
  }
  invisible(TRUE)
}

# rf_open_publication descarga solo el manifiesto. Este actualizador necesita
# materializar todos los objetos declarados antes de copiar la version fuente.
rf_materialize_app_view <- function(view) {
  rf_fetch_files(view, view$inventory$files$path)
  view$root
}

rf_refresh_app_observations <- function(processed_store, publication_root,
    output, cache) {
  if (file.exists(output) || dir.exists(output)) {
    stop("El destino de publicacion observada ya existe")
  }
  observations_current <- rf_zl_observations_current(processed_store)
  if (is.null(observations_current)) {
    stop("No hay observados ZL versionados")
  }
  source_manifest <- readRDS(file.path(publication_root, "publicacion.rds"))
  if (!identical(source_manifest$status, "ready")) {
    stop("La publicacion fuente no esta lista")
  }
  closed_through <- as.Date(observations_current$manifest$closed_through)
  publication_days <- sort(as.Date(source_manifest$dates))
  target_days <- publication_days[publication_days <= closed_through]
  if (!length(target_days)) {
    stop("El cierre ZL no intersecta la publicacion")
  }
  observations <- rf_read_zl_observations(processed_store,
    min(target_days), max(target_days), file.path(cache, "lectura_observados"))
  if (nrow(observations) &&
      any(!as.Date(observations$dia) %in% target_days)) {
    stop("Los observados ZL exceden los dias publicados")
  }

  rf_copy_publication_tree(publication_root, output)
  visited_rows <- 0L
  matched_observations <- 0L
  unmatched_observations <- 0L
  updated_days <- 0L
  for (day_text in as.character(target_days)) {
    day <- as.Date(day_text)
    path <- rf_app_partition_path(output, day, "zl_problema")
    before <- rf_read_app_partition(path, day, "zl_problema")
    day_observations <- observations[
      dia == data.table::as.IDate(day)
    ]
    score_keys <- paste(before$cluster_id, as.Date(before$dia_objetivo),
      sep = "|")
    observation_keys <- paste(day_observations$cluster_id,
      as.Date(day_observations$dia), sep = "|")
    matched_day <- sum(observation_keys %in% score_keys)
    matched_observations <- matched_observations + matched_day
    unmatched_observations <- unmatched_observations +
      nrow(day_observations) - matched_day
    after <- rf_apply_zl_observations(before, day_observations,
      closed_through)
    rf_assert_frozen_zl_scores(before, after)
    if (any(after$hay_zl_visita_efectiva == 1L &
        is.na(after$problema_zl_observado)) ||
        any(after$hay_zl_visita_efectiva != 1L &
          !is.na(after$problema_zl_observado), na.rm = TRUE)) {
      stop("Targets ZL invalidos despues de enriquecer ", day_text)
    }
    rf_write_app_partition(after, path,
      c("dia_objetivo", "modelo_id"))
    visited_rows <- visited_rows + sum(after$hay_zl_visita_efectiva == 1L)
    updated_days <- updated_days + 1L
  }
  if (nrow(observations) && matched_observations == 0L) {
    stop("Ningun observado ZL coincide con el universo puntuado")
  }

  operational_day <- as.Date(source_manifest$operational_day)
  if (operational_day <= closed_through) {
    path <- rf_app_partition_path(output, operational_day,
      "zl_problema", operational = TRUE)
    before <- rf_read_app_partition(path, operational_day, "zl_problema")
    day_observations <- observations[
      dia == data.table::as.IDate(operational_day)
    ]
    after <- rf_apply_zl_observations(before, day_observations,
      closed_through)
    rf_assert_frozen_zl_scores(before, after)
    rf_write_app_partition(after, path, "modelo_id")
  }

  manifest <- source_manifest
  manifest$publication_id <- basename(output)
  manifest$provenance$observations_zl <-
    observations_current$manifest$version_id
  manifest$zl_observed_through <- as.character(closed_through)
  manifest$label <- paste("Publicacion con observados ZL hasta",
    as.character(closed_through))
  saveRDS(manifest, file.path(output, "publicacion.rds"))
  list(manifest = manifest, updated_days = updated_days,
    visited_rows = visited_rows,
    matched_observations = matched_observations,
    unmatched_observations = unmatched_observations,
    observations_version = observations_current$manifest$version_id,
    closed_through = closed_through)
}
