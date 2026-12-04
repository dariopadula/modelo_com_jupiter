# Inicializa un almacen local de crudos desde los dos Parquet originales.
# La salida queda aislada y se coteja contra las particiones de referencia.

# Convierte la columna temporal cruda a instantes de Montevideo.
rf_bootstrap_time_vector <- function(values, family) {
  if (inherits(values, "POSIXct") && family == "com") {
    civil <- format(values, "%Y-%m-%d %H:%M:%OS6", tz = "UTC")
    result <- as.POSIXct(civil, format = "%Y-%m-%d %H:%M:%OS",
      tz = "America/Montevideo")
  } else if (inherits(values, "POSIXct")) {
    result <- as.POSIXct(values, tz = "America/Montevideo")
  } else {
    result <- as.POSIXct(as.character(values), tz = "America/Montevideo")
  }
  if (anyNA(result)) stop("La fuente contiene timestamps no interpretables")
  result
}

# Resume una fuente sin aplicar filtros de negocio ni alterar sus filas.
rf_bootstrap_source <- function(path, family) {
  path <- normalizePath(path, winslash = "/", mustWork = TRUE)
  dataset <- arrow::open_dataset(path, partitioning = NULL)
  missing <- setdiff(rf_raw_columns(family), names(dataset))
  if (length(missing)) stop("Esquema crudo incompleto en ", family)

  counts <- dplyr::collect(dplyr::count(dataset, anio_mes))
  if (!nrow(counts) || anyNA(counts$anio_mes) || any(counts$n < 0)) {
    stop("Particiones invalidas en ", family)
  }
  months <- rf_months(counts$anio_mes)
  observed <- stats::setNames(as.numeric(counts$n), as.character(counts$anio_mes))
  observed <- observed[months]

  timestamp_column <- if (family == "com") "fecha_de_reclamo" else "levante_fact"
  timestamps <- arrow::read_parquet(path, col_select = dplyr::all_of(timestamp_column),
    as_data_frame = TRUE)[[1L]]
  timestamps <- rf_bootstrap_time_vector(timestamps, family)

  list(path = path, family = family, months = months, counts = observed,
    row_count = sum(observed), min_time = min(timestamps), max_time = max(timestamps),
    md5 = unname(tools::md5sum(path)), bytes = as.numeric(file.info(path)$size))
}

# Construye una declaracion completa hasta el mes anterior y parcial para el ultimo.
rf_bootstrap_family_manifest <- function(source, object_key) {
  last_month <- max(source$months)
  last_start <- as.Date(paste0(last_month, "01"), "%Y%m%d")
  complete_through <- last_start - 1L
  scopes <- stats::setNames(rep("complete", length(source$months)), source$months)
  scopes[[last_month]] <- "month_to_date"

  list(complete_through = as.character(complete_through),
    available_through_timestamp = rf_archive_time(source$max_time),
    min_event_timestamp = rf_archive_time(source$min_time),
    max_event_timestamp = rf_archive_time(source$max_time),
    partitions_replaced = source$months,
    row_count_by_partition = as.list(source$counts),
    replacement_scope_by_partition = as.list(scopes),
    objects = list(list(key = object_key, partitions = source$months,
      row_count = source$row_count, md5 = source$md5)))
}

# Crea el manifiesto fuentes_v2 determinista de la carga inicial.
rf_bootstrap_manifest <- function(com, levante, delivery_id) {
  rf_version_id(delivery_id)
  if (!identical(com$months, levante$months)) {
    stop("COM y levantes no cubren las mismas particiones")
  }
  extract_time <- as.POSIXct(max(c(file.info(com$path)$mtime,
    file.info(levante$path)$mtime, com$max_time + 1, levante$max_time + 1)),
    origin = "1970-01-01", tz = "America/Montevideo")

  list(contract_version = "fuentes_v2", status = "lista",
    delivery_id = delivery_id, schema_version = "bootstrap_crudos_v1",
    timezone = "America/Montevideo", extract_timestamp = rf_archive_time(extract_time),
    com = rf_bootstrap_family_manifest(com, "com/datos_com.parquet"),
    levante = rf_bootstrap_family_manifest(levante, "levante/datos_levante.parquet"))
}

# Copia el original dentro de la entrega aislada y verifica su contenido.
rf_bootstrap_place_source <- function(source, destination) {
  dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
  if (file.exists(destination)) {
    if (unname(tools::md5sum(destination)) != source$md5) {
      stop("La entrega existente contiene otro archivo: ", destination)
    }
    return(invisible(destination))
  }
  if (!file.copy(source$path, destination)) {
    stop("No se pudo preparar la fuente: ", source$path)
  }
  if (unname(tools::md5sum(destination)) != source$md5) {
    stop("La fuente preparada no conserva el checksum")
  }
  invisible(destination)
}

# Persiste una entrega local reanudable sin reemplazar contenido diferente.
rf_bootstrap_write_delivery <- function(manifest, com, levante, root) {
  dir.create(root, recursive = TRUE, showWarnings = FALSE)
  rf_bootstrap_place_source(com, file.path(root, "com", "datos_com.parquet"))
  rf_bootstrap_place_source(levante, file.path(root, "levante", "datos_levante.parquet"))

  candidate <- tempfile("rf_bootstrap_manifest_", fileext = ".json")
  on.exit(unlink(candidate), add = TRUE)
  rf_write_json(manifest, candidate)
  destination <- file.path(root, "manifest.json")
  if (file.exists(destination)) {
    if (unname(tools::md5sum(destination)) != unname(tools::md5sum(candidate))) {
      stop("La entrega existente tiene otro manifiesto")
    }
  } else if (!file.copy(candidate, destination)) {
    stop("No se pudo escribir el manifiesto inicial")
  }
  invisible(destination)
}

# Copia a una entrega incremental solo las particiones necesarias del snapshot.
rf_snapshot_write_source <- function(path, family, months, destination) {
  path <- normalizePath(path, winslash = "/", mustWork = TRUE)
  months <- rf_months(months)
  dataset <- arrow::open_dataset(path, partitioning = NULL)
  missing <- setdiff(rf_raw_columns(family), names(dataset))
  if (length(missing)) stop("Esquema crudo incompleto en ", family)

  selected <- dplyr::filter(dataset, .data$anio_mes %in% !!as.integer(months))
  data <- dplyr::collect(selected)
  if (!nrow(data) || any(!as.character(data$anio_mes) %in% months)) {
    stop("El snapshot no contiene las particiones solicitadas en ", family)
  }
  dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
  arrow::write_parquet(data, destination)
  rf_bootstrap_source(destination, family)
}

# Declara las particiones objetivo; el objeto puede incluir contexto adicional.
rf_snapshot_family_manifest <- function(source, target_months, complete_through,
  object_key, object_months = source$months) {
  target_months <- rf_months(target_months)
  complete_through <- as.Date(complete_through)
  if (is.na(complete_through)) stop("Cierre completo invalido")

  observed <- source$counts
  counts <- stats::setNames(rep(0, length(target_months)), target_months)
  common <- intersect(names(observed), target_months)
  counts[common] <- observed[common]
  scopes <- vapply(target_months, function(month) {
    start <- as.Date(paste0(month, "01"), "%Y%m%d")
    month_end <- seq(start, by = "month", length.out = 2L)[[2L]] - 1L
    if (month_end <= complete_through) "complete" else "month_to_date"
  }, character(1))
  if (sum(scopes == "month_to_date") > 1L) {
    stop("La entrega dejaria mas de un mes abierto")
  }

  list(complete_through = as.character(complete_through),
    available_through_timestamp = rf_archive_time(source$max_time),
    min_event_timestamp = rf_archive_time(source$min_time),
    max_event_timestamp = rf_archive_time(source$max_time),
    partitions_replaced = target_months,
    row_count_by_partition = as.list(counts),
    replacement_scope_by_partition = as.list(scopes),
    objects = list(list(key = object_key, partitions = rf_months(object_months),
      row_count = source$row_count, md5 = source$md5)))
}

# Prepara una entrega fuentes_v2 desde snapshots completos sin reconstruir derivados.
rf_prepare_snapshot_delivery <- function(com_path, levante_path, output_root,
  delivery_id, first_month, complete_through, context_days = 90L) {
  rf_version_id(delivery_id)
  first_month <- rf_months(first_month)
  if (length(first_month) != 1L) stop("Se requiere un unico primer mes")
  if (dir.exists(output_root) || file.exists(output_root)) {
    stop("La salida debe ser nueva: ", output_root)
  }

  com_all <- rf_bootstrap_source(com_path, "com")
  levante_all <- rf_bootstrap_source(levante_path, "levante")
  shared_months <- intersect(com_all$months, levante_all$months)
  if (!length(shared_months)) stop("Los snapshots no comparten ningun mes")
  last_month <- max(shared_months)
  first_date <- as.Date(paste0(first_month, "01"), "%Y%m%d")
  last_date <- as.Date(paste0(last_month, "01"), "%Y%m%d")
  if (is.na(first_date) || first_date > last_date) stop("Rango incremental invalido")
  target_months <- format(seq(first_date, last_date, by = "month"), "%Y%m")
  # anio_mes describe la particion de extraccion y no garantiza que levante_fact
  # caiga dentro del mismo mes. Se conserva la historia disponible de levantes
  # hasta el corte para acreditar el contexto por la fecha efectiva.
  context_months <- levante_all$months[levante_all$months <= last_month]

  dir.create(output_root, recursive = TRUE, showWarnings = FALSE)
  completed <- FALSE
  on.exit(if (!completed) unlink(output_root, recursive = TRUE), add = TRUE)
  com_key <- "com/datos_com.parquet"
  levante_key <- "levante/datos_levante.parquet"
  com <- rf_snapshot_write_source(com_path, "com", target_months,
    file.path(output_root, com_key))
  levante <- rf_snapshot_write_source(levante_path, "levante", context_months,
    file.path(output_root, levante_key))

  extract_time <- as.POSIXct(max(c(file.info(com_path)$mtime,
    file.info(levante_path)$mtime, com$max_time + 1, levante$max_time + 1)),
    origin = "1970-01-01", tz = "America/Montevideo")
  manifest <- list(contract_version = "fuentes_v2", status = "lista",
    delivery_id = delivery_id, schema_version = "snapshot_incremental_v1",
    timezone = "America/Montevideo", extract_timestamp = rf_archive_time(extract_time),
    com = rf_snapshot_family_manifest(com, target_months, complete_through, com_key,
      target_months),
    levante = rf_snapshot_family_manifest(levante, target_months, complete_through,
      levante_key, context_months))
  rf_validate_delivery(manifest, context_days = context_days)
  rf_write_json(manifest, file.path(output_root, "manifest.json"))
  completed <- TRUE

  invisible(list(delivery_id = delivery_id, output_root = output_root,
    target_months = target_months, context_months = context_months,
    rows = c(com = com$row_count, levante = levante$row_count)))
}

# Ordena una particion para comparar contenido sin imponer orden fisico al Parquet.
rf_bootstrap_sorted_hash <- function(data) {
  data <- data.table::as.data.table(data)
  data.table::setorderv(data, names(data), na.last = TRUE)
  rf_raw_logical_hash(data)
}

# Coteja todas las particiones canonicas con la referencia ya verificada.
rf_bootstrap_compare <- function(store, reference_com, reference_levante, cache) {
  current <- rf_raw_current(store)
  if (is.null(current)) stop("El bootstrap no activo una version canonica")
  records <- rf_raw_records(current$manifest$partitions)
  expected <- list(com = normalizePath(reference_com, winslash = "/", mustWork = TRUE),
    levante = normalizePath(reference_levante, winslash = "/", mustWork = TRUE))
  totals <- c(com = 0, levante = 0)

  for (family in names(expected)) {
    reference <- arrow::open_dataset(expected[[family]])
    family_records <- Filter(function(record) identical(record$family, family), records)
    reference_months <- rf_months(dplyr::collect(dplyr::distinct(reference, anio_mes))$anio_mes)
    record_months <- sort(vapply(family_records, function(record) {
      as.character(record$anio_mes)
    }, character(1)))
    if (!identical(record_months, reference_months)) {
      stop("Particiones distintas en ", family)
    }

    for (record in family_records) {
      month <- as.character(record$anio_mes)
      canonical <- rf_raw_existing_partition(store, record,
        file.path(cache, "canonical", family))
      comparison <- dplyr::collect(dplyr::filter(reference,
        anio_mes == !!as.integer(month)))
      if (!setequal(names(canonical), names(comparison))) {
        stop("Columnas distintas en ", family, "/", month)
      }
      comparison <- as.data.frame(comparison)[, names(canonical), drop = FALSE]
      if (is.integer(canonical$anio_mes)) {
        comparison$anio_mes <- as.integer(comparison$anio_mes)
      } else if (is.double(canonical$anio_mes)) {
        comparison$anio_mes <- as.double(comparison$anio_mes)
      } else {
        comparison$anio_mes <- as.character(comparison$anio_mes)
      }
      if (nrow(canonical) != nrow(comparison) ||
          !identical(rf_bootstrap_sorted_hash(canonical),
            rf_bootstrap_sorted_hash(comparison))) {
        stop("Contenido distinto en ", family, "/", month)
      }
      totals[[family]] <- totals[[family]] + nrow(canonical)
    }
  }
  totals
}

# Ejecuta entrega, archivo, conciliacion y cotejo dentro de una raiz nueva.
rf_bootstrap_local <- function(com_path, levante_path, reference_com,
  reference_levante, output_root, delivery_id = "bootstrap_20260915") {
  output_root <- normalizePath(output_root, winslash = "/", mustWork = FALSE)
  dir.create(output_root, recursive = TRUE, showWarnings = FALSE)
  output_root <- normalizePath(output_root, winslash = "/", mustWork = TRUE)

  com <- rf_bootstrap_source(com_path, "com")
  levante <- rf_bootstrap_source(levante_path, "levante")
  manifest <- rf_bootstrap_manifest(com, levante, delivery_id)
  delivery_root <- file.path(output_root, "ingesta")
  rf_bootstrap_write_delivery(manifest, com, levante, delivery_root)

  delivery <- list(delivery_id = delivery_id, raw_com_path = delivery_root,
    raw_levante_path = delivery_root, manifest = manifest)
  processed_root <- file.path(output_root, "procesado")
  store <- list(backend = "local", root = processed_root)
  dir.create(processed_root, recursive = TRUE, showWarnings = FALSE)
  cache <- file.path(output_root, "cache")
  archived <- rf_archive_delivery(delivery, store, file.path(cache, "archivo"),
    context_days = 0L)
  reconciled <- rf_reconcile_raw_delivery(store, delivery_id,
    file.path(cache, "reconciliacion"))
  totals <- rf_bootstrap_compare(store, reference_com, reference_levante,
    file.path(cache, "cotejo"))
  unlink(cache, recursive = TRUE)
  dir.create(file.path(output_root, "app"), showWarnings = FALSE)

  invisible(list(delivery_id = delivery_id, output_root = output_root,
    archive_status = archived$status, reconcile_status = reconciled$status,
    months = com$months, totals = totals))
}
