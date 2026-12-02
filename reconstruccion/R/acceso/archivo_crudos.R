# Archiva entregas crudas validadas sin reconciliarlas con el almacen canonico.
# El manifiesto se escribe al final y funciona como confirmacion de la entrega.

# Formatea un instante contractual con offset explicito de Montevideo.
rf_archive_time <- function(value) {
  value <- as.POSIXct(value, tz = "America/Montevideo")
  formatted <- format(value, "%Y-%m-%dT%H:%M:%S%z", tz = "America/Montevideo")
  sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", formatted)
}

# Explicita la cobertura inclusiva de una particion completa o month_to_date.
rf_archive_family_coverage <- function(item, family) {
  months <- rf_months(item$partitions_replaced)
  scopes <- unlist(item$replacement_scope_by_partition)
  available <- rf_delivery_time(item$available_through_timestamp)
  closed <- as.Date(item$complete_through)

  lapply(months, function(month) {
    start_date <- as.Date(paste0(month, "01"), "%Y%m%d")
    next_month <- seq(start_date, by = "month", length.out = 2L)[[2L]]
    month_end <- next_month - 1L
    scope <- unname(scopes[[month]])

    if (scope == "complete") {
      if (is.na(closed) || closed < month_end) {
        stop("Particion complete sin cierre mensual acreditado: ", family, "/", month)
      }
      through <- as.POSIXct(paste(next_month, "00:00:00"), tz = "America/Montevideo") - 1
    } else if (scope == "month_to_date") {
      if (format(available, "%Y%m", tz = "America/Montevideo") != month) {
        stop("Particion month_to_date incompatible con disponibilidad: ", family, "/", month)
      }
      through <- available
    } else {
      stop("Alcance de reemplazo no soportado: ", family, "/", month)
    }

    list(anio_mes = month, replacement_scope = scope,
      source_row_count = as.numeric(item$row_count_by_partition[[month]]),
      coverage_from = rf_archive_time(as.POSIXct(paste(start_date, "00:00:00"),
        tz = "America/Montevideo")),
      coverage_through = rf_archive_time(through), coverage_boundary = "inclusive",
      complete_through = as.character(closed),
      available_through_timestamp = rf_archive_time(available))
  })
}

# Construye un manifiesto determinista para detectar repeticiones y colisiones.
rf_archive_manifest <- function(delivery, context_days = 90L) {
  manifest <- delivery$manifest
  rf_validate_delivery(manifest, context_days = context_days)
  if (!requireNamespace("digest", quietly = TRUE)) stop("Se requiere digest instalado")

  coverage <- unlist(lapply(c("com", "levante"), function(family) {
    records <- rf_archive_family_coverage(manifest[[family]], family)
    lapply(records, function(record) c(list(family = family), record))
  }), recursive = FALSE)

  objects <- unlist(lapply(c("com", "levante"), function(family) {
    source_root <- delivery[[paste0("raw_", family, "_path")]]
    lapply(rf_delivery_objects(manifest[[family]]), function(object) {
      if (!is.character(object$md5) || length(object$md5) != 1L ||
          !grepl("^[0-9a-f]{32}$", object$md5)) {
        stop("El archivo crudo exige checksum por objeto: ", family)
      }
      source_path <- file.path(source_root, object$key)
      if (!file.exists(source_path) || dir.exists(source_path)) {
        stop("Objeto materializado ausente: ", object$key)
      }
      observed_md5 <- unname(tools::md5sum(source_path))
      if (!identical(observed_md5, object$md5)) stop("Checksum materializado incorrecto: ", object$key)

      list(family = family, source_key = object$key,
        archive_key = paste("archivo", manifest$delivery_id, "objects", object$key, sep = "/"),
        partitions = rf_months(object$partitions), row_count = as.numeric(object$row_count),
        bytes = as.numeric(file.info(source_path)$size), md5 = object$md5,
        source_path = normalizePath(source_path, winslash = "/", mustWork = TRUE))
    })
  }), recursive = FALSE)
  objects <- objects[order(vapply(objects, function(x) paste(x$family, x$source_key), character(1)))]
  if (anyDuplicated(vapply(objects, function(x) x$archive_key, character(1)))) {
    stop("Dos objetos de la entrega producirian la misma clave archivada")
  }

  public_objects <- lapply(objects, function(object) object[setdiff(names(object), "source_path")])
  archive <- list(archive_contract_version = "crudos_v1", status = "archivada",
    delivery_id = manifest$delivery_id, source_contract_version = manifest$contract_version,
    schema_version = as.character(manifest$schema_version), timezone = manifest$timezone,
    extract_timestamp = rf_archive_time(rf_delivery_time(manifest$extract_timestamp)),
    coverage = coverage, objects = public_objects)
  archive$archive_fingerprint <- digest::digest(archive, algo = "sha256", serialize = TRUE)

  list(manifest = archive, objects = objects,
    manifest_key = paste("archivo", manifest$delivery_id, "manifest.json", sep = "/"))
}

# Descarga un objeto archivado y verifica su checksum declarado.
rf_archive_verify_object <- function(store, object, cache) {
  destination <- tempfile("rf_archive_verify_", tmpdir = cache)
  on.exit(unlink(destination), add = TRUE)
  rf_store_get(store, object$archive_key, destination)
  identical(unname(tools::md5sum(destination)), object$md5)
}

# Archiva una entrega. Una repeticion identica es no-op; el mismo ID con otro
# contenido se rechaza. Objetos escritos antes de una interrupcion se reutilizan.
rf_archive_delivery <- function(delivery, store, cache, fail_before_manifest = FALSE,
  context_days = 90L) {
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  candidate <- rf_archive_manifest(delivery, context_days = context_days)

  if (rf_store_has(store, candidate$manifest_key)) {
    existing <- rf_store_json(store, candidate$manifest_key)
    if (!identical(existing$archive_fingerprint, candidate$manifest$archive_fingerprint)) {
      stop("Colision de delivery_id con contenido diferente: ", candidate$manifest$delivery_id)
    }
    for (object in candidate$manifest$objects) {
      if (!rf_store_has(store, object$archive_key) ||
          !rf_archive_verify_object(store, object, cache)) {
        stop("Entrega confirmada con objeto ausente o corrupto: ", object$archive_key)
      }
    }
    return(invisible(list(status = "sin_cambios", delivery_id = candidate$manifest$delivery_id,
      manifest_key = candidate$manifest_key, archive_fingerprint = candidate$manifest$archive_fingerprint)))
  }

  for (index in seq_along(candidate$objects)) {
    object <- candidate$objects[[index]]
    public_object <- candidate$manifest$objects[[index]]
    if (rf_store_has(store, object$archive_key)) {
      if (!rf_archive_verify_object(store, public_object, cache)) {
        stop("Objeto parcial incompatible: ", object$archive_key)
      }
    } else {
      rf_store_put(store, object$archive_key, object$source_path)
      if (!rf_archive_verify_object(store, public_object, cache)) {
        stop("Fallo de integridad al archivar: ", object$archive_key)
      }
    }
  }

  if (isTRUE(fail_before_manifest)) stop("Fallo simulado antes de confirmar manifiesto")

  manifest_path <- tempfile("rf_archive_manifest_", tmpdir = cache, fileext = ".json")
  on.exit(unlink(manifest_path), add = TRUE)
  rf_write_json(candidate$manifest, manifest_path)
  rf_store_put(store, candidate$manifest_key, manifest_path)
  confirmed <- rf_store_json(store, candidate$manifest_key)
  if (!identical(confirmed$archive_fingerprint, candidate$manifest$archive_fingerprint)) {
    stop("Manifiesto archivado incompatible")
  }

  invisible(list(status = "archivada", delivery_id = candidate$manifest$delivery_id,
    manifest_key = candidate$manifest_key,
    archive_fingerprint = candidate$manifest$archive_fingerprint))
}
