# Reconcilia entregas archivadas en particiones crudas inmutables. El puntero
# current.json se activa al final; no calcula bases, features ni checkpoint.

# Normaliza listas de registros leidas desde JSON, simplificadas o no.
rf_raw_records <- function(value) {
  if (is.null(value)) return(list())
  if (is.data.frame(value)) {
    return(lapply(seq_len(nrow(value)), function(index) {
      record <- lapply(value, function(column) {
        cell <- column[[index]]
        if (is.list(cell) && length(cell) == 1L) cell[[1L]] else cell
      })
      names(record) <- names(value)
      record
    }))
  }
  if (!is.list(value)) stop("Inventario crudo invalido")
  value
}

# Hash logico sensible a columnas, tipos, NA, valores y orden de filas.
rf_raw_logical_hash <- function(data) {
  if (!requireNamespace("digest", quietly = TRUE)) stop("Se requiere digest instalado")
  data <- as.data.frame(data, stringsAsFactors = FALSE)
  values <- lapply(data, function(column) {
    if (inherits(column, c("POSIXct", "Date"))) as.numeric(column) else unname(column)
  })
  signature <- list(names = names(data), classes = lapply(data, class),
    values = values)
  digest::digest(signature, algo = "sha256", serialize = TRUE)
}

# Compara contenido de particiones sin depender del orden fisico del Parquet.
rf_raw_partition_content_hash <- function(data) {
  data <- data.table::as.data.table(data.table::copy(data))
  data.table::setorderv(data, names(data), na.last = TRUE)
  rf_raw_logical_hash(data)
}

rf_raw_schema_signature <- function(data) {
  paste(vapply(names(data), function(column) {
    paste(column, paste(class(data[[column]]), collapse = "/"), sep = ":")
  }, character(1)), collapse = "|")
}

# Convierte timestamps crudos civiles o con offset a instantes de Montevideo.
rf_raw_event_time <- function(data, family) {
  column <- if (family == "com") "fecha_de_reclamo" else "levante_fact"
  if (!column %in% names(data)) stop("Falta timestamp de cobertura en ", family)
  values <- data[[column]]
  if (inherits(values, "POSIXct")) {
    if (family == "com") {
      # El snapshot COM fue escrito como timestamp UTC sin zona, pero sus
      # numeros de reloj representan hora civil de Montevideo.
      civil <- format(values, "%Y-%m-%d %H:%M:%OS6", tz = "UTC")
      return(as.POSIXct(civil, format = "%Y-%m-%d %H:%M:%OS", tz = "America/Montevideo"))
    }
    return(values)
  }
  parsed <- vapply(as.character(values), function(value) {
    if (is.na(value)) return(NA_real_)
    as.numeric(rf_delivery_time(value))
  }, numeric(1))
  as.POSIXct(parsed, origin = "1970-01-01", tz = "America/Montevideo")
}

# Abre el manifiesto actual y comprueba que el puntero refiera a esa version.
rf_raw_current <- function(store) {
  if (!rf_store_has(store, "crudos/current.json")) return(NULL)
  pointer <- rf_store_json(store, "crudos/current.json")
  if (!identical(pointer$contract_version, "crudos_pointer_v1") ||
      !is.character(pointer$manifest_key) || length(pointer$manifest_key) != 1L) {
    stop("Puntero de crudos invalido")
  }
  manifest <- rf_store_json(store, pointer$manifest_key)
  if (!identical(manifest$contract_version, "crudos_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(pointer$manifest_fingerprint, manifest$manifest_fingerprint)) {
    stop("Version canonica de crudos incoherente")
  }
  list(pointer = pointer, manifest = manifest)
}

# Descarga y verifica un Parquet inmutable del almacen.
rf_raw_download <- function(store, object, cache) {
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  destination <- file.path(cache, paste0(object$md5, ".parquet"))
  if (!file.exists(destination) || unname(tools::md5sum(destination)) != object$md5) {
    rf_store_get(store, object$object_key, destination)
  }
  if (unname(tools::md5sum(destination)) != object$md5) {
    stop("Checksum de particion cruda incorrecto: ", object$object_key)
  }
  destination
}

# Lee los objetos archivados que contienen una familia/particion declarada.
rf_raw_source_partition <- function(store, archive_manifest, family, month, cache) {
  objects <- Filter(function(object) {
    identical(object$family, family) && month %in% as.character(unlist(object$partitions))
  }, rf_raw_records(archive_manifest$objects))
  if (!length(objects)) stop("Entrega archivada sin objeto para ", family, "/", month)

  tables <- lapply(objects, function(object) {
    archived <- list(object_key = object$archive_key, md5 = object$md5)
    path <- rf_raw_download(store, archived, cache)
    dataset <- arrow::open_dataset(path, partitioning = NULL)
    if (length(setdiff(rf_raw_columns(family), names(dataset)))) {
      stop("Esquema archivado incompleto: ", family, "/", month)
    }
    dplyr::collect(dplyr::filter(dataset, anio_mes == !!as.integer(month)))
  })
  data.table::rbindlist(tables, use.names = TRUE, fill = FALSE)
}

# Lee una particion de la version canonica previa.
rf_raw_existing_partition <- function(store, record, cache) {
  path <- rf_raw_download(store, record, cache)
  data.table::as.data.table(arrow::read_parquet(path))
}

# Aplica cobertura completa o month_to_date y conserva lo exterior al intervalo.
rf_raw_merge_partition <- function(source, existing, coverage, family) {
  expected <- as.numeric(coverage$source_row_count)
  if (nrow(source) != expected) {
    stop("Conteo fuente distinto del manifiesto: ", family, "/", coverage$anio_mes)
  }
  if (nrow(source) && any(as.character(source$anio_mes) != coverage$anio_mes)) {
    stop("Fuente contiene filas fuera de su particion declarada")
  }
  # Una entrega puede actualizar solo las marcas de cierre conservando los
  # mismos datos. Esto tambien evita interpretar levante_fact como clave de
  # particion cuando hay registros tardios en anio_mes.
  if (!is.null(existing) && nrow(source) == nrow(existing) &&
      identical(rf_raw_partition_content_hash(source),
        rf_raw_partition_content_hash(existing))) {
    return(source)
  }
  if (coverage$replacement_scope == "complete") return(source)
  if (coverage$replacement_scope != "month_to_date") stop("Cobertura no soportada")
  # En la primera version no existe contenido exterior que preservar. La
  # particion declarada y su conteo son la autoridad, incluidos registros
  # tardios cuya fecha_fact puede caer antes del inicio civil del mes.
  if (is.null(existing)) return(source)

  from <- rf_delivery_time(coverage$coverage_from)
  through <- rf_delivery_time(coverage$coverage_through)
  source_time <- rf_raw_event_time(source, family)
  if (anyNA(source_time) || any(source_time < from | source_time > through)) {
    stop("Fuente month_to_date fuera del intervalo declarado: ", family)
  }
  existing_time <- rf_raw_event_time(existing, family)
  if (anyNA(existing_time)) stop("Historico canonico con timestamps invalidos")
  outside <- existing[existing_time < from | existing_time > through]
  data.table::rbindlist(list(source, outside), use.names = TRUE, fill = FALSE)
}

# Escribe, relee y describe una particion candidata antes de persistirla.
rf_raw_stage_partition <- function(data, family, month, staging) {
  path <- file.path(staging, family, paste0("anio_mes=", month), "part-00000.parquet")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  arrow::write_parquet(data, path)
  reread <- data.table::as.data.table(arrow::read_parquet(path))
  logical_hash <- rf_raw_logical_hash(data)
  if (!identical(logical_hash, rf_raw_logical_hash(reread))) {
    stop("Relectura de staging no equivalente: ", family, "/", month)
  }
  md5 <- unname(tools::md5sum(path))
  list(family = family, anio_mes = month,
    object_key = paste("crudos", "partitions", family, paste0("anio_mes=", month),
      paste0(logical_hash, "_", md5, ".parquet"), sep = "/"),
    row_count = nrow(reread), logical_hash = logical_hash, md5 = md5,
    bytes = as.numeric(file.info(path)$size), schema_signature = rf_raw_schema_signature(reread),
    staged_path = normalizePath(path, winslash = "/", mustWork = TRUE))
}

# Reconcilia una entrega archivada y activa una version coherente al final.
rf_reconcile_raw_delivery <- function(store, delivery_id, cache,
  fail_at = c("none", "after_staging", "after_objects", "after_manifest")) {
  fail_at <- match.arg(fail_at)
  rf_version_id(delivery_id)
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  archive_key <- paste("archivo", delivery_id, "manifest.json", sep = "/")
  if (!rf_store_has(store, archive_key)) stop("Entrega no archivada: ", delivery_id)
  archive <- rf_store_json(store, archive_key)
  if (!identical(archive$archive_contract_version, "crudos_v1") ||
      !identical(archive$status, "archivada")) stop("Manifiesto de archivo crudo invalido")

  current <- rf_raw_current(store)
  if (!is.null(current) && identical(current$manifest$archive_fingerprint,
      archive$archive_fingerprint)) {
    return(invisible(list(status = "sin_cambios", version_id = current$manifest$version_id,
      manifest_key = current$pointer$manifest_key)))
  }
  if (!is.null(current) && rf_delivery_time(archive$extract_timestamp) <
      rf_delivery_time(current$manifest$extract_timestamp)) {
    stop("La entrega es anterior a la version canonica vigente")
  }

  previous_records <- if (is.null(current)) list() else rf_raw_records(current$manifest$partitions)
  coverage <- rf_raw_records(archive$coverage)
  target_ids <- vapply(coverage, function(record) paste(record$family, record$anio_mes), character(1))
  retained <- Filter(function(record) {
    !paste(record$family, record$anio_mes) %in% target_ids
  }, previous_records)

  staging <- file.path(cache, paste0("staging_", delivery_id))
  if (dir.exists(staging)) unlink(staging, recursive = TRUE)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  new_records <- lapply(coverage, function(record) {
    source <- rf_raw_source_partition(store, archive, record$family, record$anio_mes,
      file.path(cache, "downloads"))
    previous <- Filter(function(item) identical(item$family, record$family) &&
      identical(as.character(item$anio_mes), as.character(record$anio_mes)), previous_records)
    existing <- if (length(previous)) {
      rf_raw_existing_partition(store, previous[[1L]], file.path(cache, "downloads"))
    } else NULL
    merged <- rf_raw_merge_partition(source, existing, record, record$family)
    staged <- rf_raw_stage_partition(merged, record$family, record$anio_mes, staging)
    c(staged, list(replacement_scope = record$replacement_scope,
      coverage_from = record$coverage_from, coverage_through = record$coverage_through,
      source_row_count = record$source_row_count, delivery_id = delivery_id))
  })
  if (fail_at == "after_staging") stop("Fallo simulado despues de staging")

  for (record in new_records) {
    if (rf_store_has(store, record$object_key)) {
      stored <- rf_raw_download(store, record, file.path(cache, "downloads"))
      if (!identical(rf_raw_logical_hash(arrow::read_parquet(stored)), record$logical_hash)) {
        stop("Colision de objeto crudo por contenido")
      }
    } else {
      rf_store_put(store, record$object_key, record$staged_path)
      rf_raw_download(store, record, file.path(cache, "downloads"))
    }
  }
  if (fail_at == "after_objects") stop("Fallo simulado despues de objetos")

  public_records <- lapply(c(retained, new_records), function(record) {
    record[setdiff(names(record), "staged_path")]
  })
  public_records <- public_records[order(vapply(public_records, function(record) {
    paste(record$family, record$anio_mes)
  }, character(1)))]
  if (anyDuplicated(vapply(public_records, function(record) paste(record$family,
      record$anio_mes), character(1)))) stop("Inventario con particiones duplicadas")

  version_id <- paste0(delivery_id, "_", substr(archive$archive_fingerprint, 1L, 12L))
  manifest <- list(contract_version = "crudos_store_v1", status = "ready",
    version_id = version_id, delivery_id = delivery_id,
    archive_fingerprint = archive$archive_fingerprint,
    extract_timestamp = archive$extract_timestamp,
    previous_version_id = if (is.null(current)) NULL else current$manifest$version_id,
    partitions = public_records)
  manifest$manifest_fingerprint <- digest::digest(manifest, algo = "sha256", serialize = TRUE)
  manifest_key <- paste("crudos", "versions", version_id, "manifest.json", sep = "/")
  manifest_path <- file.path(staging, "manifest.json")
  rf_write_json(manifest, manifest_path)
  if (rf_store_has(store, manifest_key)) {
    existing_manifest <- rf_store_json(store, manifest_key)
    if (!identical(existing_manifest$manifest_fingerprint, manifest$manifest_fingerprint)) {
      stop("Colision de version cruda")
    }
  } else {
    rf_store_put(store, manifest_key, manifest_path)
  }
  if (fail_at == "after_manifest") stop("Fallo simulado despues del manifiesto")

  pointer <- list(contract_version = "crudos_pointer_v1", version_id = version_id,
    manifest_key = manifest_key, manifest_fingerprint = manifest$manifest_fingerprint)
  pointer_path <- file.path(staging, "current.json")
  rf_write_json(pointer, pointer_path)
  rf_store_put(store, "crudos/current.json", pointer_path)
  confirmed <- rf_raw_current(store)
  if (!identical(confirmed$manifest$manifest_fingerprint, manifest$manifest_fingerprint)) {
    stop("No se confirmo la version de crudos")
  }

  invisible(list(status = "reconciliada", version_id = version_id,
    manifest_key = manifest_key, partitions = public_records))
}
