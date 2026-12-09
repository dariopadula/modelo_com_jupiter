# Versiona observados ZL como capa independiente de features y scores.
# Solo activa el puntero despues de validar particiones y manifiesto.

rf_zl_observations_current <- function(store) {
  key <- "observados/zona_limpia/current.json"
  if (!rf_store_has(store, key)) return(NULL)
  pointer <- rf_store_json(store, key)
  manifest <- rf_store_json(store, pointer$manifest_key)
  if (!identical(pointer$contract_version,
      "zl_observations_pointer_v1") ||
      !identical(manifest$contract_version,
        "zl_observations_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(pointer$manifest_fingerprint,
        manifest$manifest_fingerprint)) {
    stop("Version de observados ZL incoherente")
  }
  list(pointer = pointer, manifest = manifest)
}

rf_zl_observation_records <- function(value) {
  rf_processed_records(value)
}

rf_stage_zl_observation_partition <- function(data, month, staging) {
  data <- data.table::copy(data.table::as.data.table(data))
  if ("anio_mes" %in% names(data)) data[, anio_mes := NULL]
  data.table::setorder(data, dia, cluster_id)
  if (anyDuplicated(data, by = c("dia", "cluster_id"))) {
    stop("Observados ZL duplicados en ", month)
  }
  path <- file.path(staging, paste0("anio_mes=", month),
    "part-00000.parquet")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  arrow::write_parquet(data, path, compression = "snappy")
  reread <- data.table::as.data.table(arrow::read_parquet(path))
  logical_hash <- rf_processed_hash(data)
  if (!identical(logical_hash, rf_processed_hash(reread))) {
    stop("Relectura no equivalente de observados ZL: ", month)
  }
  md5 <- unname(tools::md5sum(path))
  list(
    anio_mes = as.character(month),
    object_key = paste("observados/zona_limpia/partitions",
      paste0("anio_mes=", month),
      paste0(logical_hash, "_", md5, ".parquet"), sep = "/"),
    row_count = nrow(reread), columns = names(reread),
    logical_hash = logical_hash, md5 = md5, extension = "parquet",
    staged_path = path
  )
}

rf_read_zl_observation_record <- function(store, record, cache) {
  rf_processed_download(store, record, cache)
}

rf_write_zl_observations <- function(store, observations, closed_through,
    source_id, cache) {
  observations <- data.table::copy(data.table::as.data.table(observations))
  closed_through <- as.Date(closed_through)
  if (length(closed_through) != 1L || is.na(closed_through)) {
    stop("Cierre ZL invalido")
  }
  rf_text(source_id, "source_id observados ZL")

  required <- c("version_cluster", "cluster_id", "dia",
    "n_zl_visitas_efectivas", "n_zl_problema_comparable",
    "hay_zl_visita_efectiva", "hay_zl_problema_comparable")
  missing <- setdiff(required, names(observations))
  if (length(missing)) {
    stop("Observados ZL incompletos: ", paste(missing, collapse = ", "))
  }
  observations[, `:=`(
    version_cluster = as.character(version_cluster),
    cluster_id = as.character(cluster_id),
    dia = data.table::as.IDate(dia)
  )]
  if (nrow(observations) &&
      (any(observations$dia > data.table::as.IDate(closed_through)) ||
       anyDuplicated(observations, by = c("dia", "cluster_id")) ||
       data.table::uniqueN(observations$version_cluster) != 1L)) {
    stop("Claves, version o cierre invalidos en observados ZL")
  }

  current <- rf_zl_observations_current(store)
  previous_records <- if (is.null(current)) list() else
    rf_zl_observation_records(current$manifest$partitions)
  previous_version <- if (is.null(current)) NULL else
    current$manifest$version_id
  if (!is.null(current) &&
      closed_through < as.Date(current$manifest$closed_through)) {
    stop("El cierre ZL no puede retroceder")
  }

  staging <- tempfile("observados_zl_", tmpdir = cache)
  dir.create(staging, recursive = TRUE)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  incoming_months <- if (nrow(observations)) {
    sort(unique(format(as.Date(observations$dia), "%Y%m")))
  } else {
    character()
  }
  new_records <- list()
  for (month in incoming_months) {
    incoming <- observations[format(as.Date(dia), "%Y%m") == month]
    old <- Filter(function(record) {
      identical(as.character(record$anio_mes), month)
    }, previous_records)
    existing <- if (length(old)) {
      data.table::as.data.table(arrow::read_parquet(
        rf_read_zl_observation_record(store, old[[1L]],
          file.path(cache, "lectura"))))
    } else {
      incoming[0L]
    }
    existing[, dia := data.table::as.IDate(dia)]
    incoming[, dia := data.table::as.IDate(dia)]
    existing <- existing[!incoming, on = c("dia", "cluster_id")]
    merged <- data.table::rbindlist(list(existing, incoming),
      use.names = TRUE, fill = FALSE)
    new_records[[length(new_records) + 1L]] <-
      rf_stage_zl_observation_partition(merged, month, staging)
  }
  retained <- Filter(function(record) {
    !as.character(record$anio_mes) %in% incoming_months
  }, previous_records)
  for (record in new_records) {
    rf_processed_put_record(store, record, file.path(cache, "verificacion"))
  }
  public <- c(retained, lapply(new_records, rf_processed_public_record))
  public <- public[order(vapply(public, function(record) {
    as.character(record$anio_mes)
  }, character(1)))]

  seed <- list(public, as.character(closed_through), source_id)
  version_id <- paste0("zl_observations_",
    format(closed_through, "%Y%m%d"), "_",
    substr(digest::digest(seed, algo = "sha256"), 1L, 12L))
  if (!is.null(current) &&
      identical(current$manifest$version_id, version_id)) {
    return(invisible(list(status = "sin_cambios", version_id = version_id,
      closed_through = closed_through,
      rows = sum(vapply(public, function(record) {
        as.integer(record$row_count)
      }, integer(1))))))
  }
  manifest <- list(
    contract_version = "zl_observations_store_v1", status = "ready",
    version_id = version_id, previous_version_id = previous_version,
    closed_through = as.character(closed_through), source_id = source_id,
    partitions = public
  )
  manifest$manifest_fingerprint <- digest::digest(manifest, algo = "sha256")
  manifest_key <- paste("observados/zona_limpia/versions", version_id,
    "manifest.json", sep = "/")
  manifest_path <- rf_write_json(manifest,
    file.path(staging, "manifest.json"))
  if (!rf_store_has(store, manifest_key)) {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(
    contract_version = "zl_observations_pointer_v1",
    version_id = version_id, manifest_key = manifest_key,
    manifest_fingerprint = manifest$manifest_fingerprint
  )
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "observados/zona_limpia/current.json", pointer_path)
  confirmed <- rf_zl_observations_current(store)
  if (!identical(confirmed$manifest$version_id, version_id)) {
    stop("No se activaron los observados ZL")
  }
  invisible(list(status = "activada", version_id = version_id,
    closed_through = closed_through,
    rows = sum(vapply(public, function(record) {
      as.integer(record$row_count)
    }, integer(1)))))
}

rf_read_zl_observations <- function(store, from, through, cache) {
  current <- rf_zl_observations_current(store)
  if (is.null(current)) return(data.table::data.table())
  from <- as.Date(from)
  through <- as.Date(through)
  months <- unique(format(seq(from, through, by = "day"), "%Y%m"))
  records <- Filter(function(record) {
    as.character(record$anio_mes) %in% months
  }, rf_zl_observation_records(current$manifest$partitions))
  if (!length(records)) return(data.table::data.table())

  parts <- lapply(records, function(record) {
    data.table::as.data.table(arrow::read_parquet(
      rf_read_zl_observation_record(store, record, cache)))
  })
  observations <- data.table::rbindlist(parts, use.names = TRUE, fill = FALSE)
  observations[, dia := data.table::as.IDate(dia)]
  observations[
    dia >= data.table::as.IDate(from) & dia <= data.table::as.IDate(through)
  ]
}
