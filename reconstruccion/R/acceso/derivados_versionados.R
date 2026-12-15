# Versiona derivados Parquet inmutables y activa el puntero solo al final.

rf_processed_records <- function(value) {
  if (is.null(value)) return(list())
  if (is.data.frame(value)) {
    return(lapply(seq_len(nrow(value)), function(i) lapply(value, function(x) x[[i]])))
  }
  value
}

rf_processed_tables <- function() {
  c("assignments", "base", "features")
}

rf_processed_hash <- function(data) {
  values <- lapply(data, function(x) {
    if (inherits(x, c("Date", "POSIXct"))) as.numeric(x) else unname(x)
  })
  classes <- lapply(data, function(x) {
    if (inherits(x, "POSIXct")) "POSIXct" else if (inherits(x, "Date")) "Date" else class(x)
  })
  digest::digest(list(names = names(data), classes = classes, values = values),
    algo = "sha256", serialize = TRUE)
}

rf_processed_equivalent <- function(before, after) {
  before <- data.table::as.data.table(before)
  after <- data.table::as.data.table(after)
  if (!identical(names(before), names(after)) || nrow(before) != nrow(after)) {
    return(FALSE)
  }
  normalize <- function(value) {
    if (inherits(value, c("POSIXct", "Date"))) return(as.numeric(value))
    if (is.factor(value)) return(as.character(value))
    unname(value)
  }
  all(vapply(names(before), function(column) {
    isTRUE(all.equal(normalize(before[[column]]), normalize(after[[column]]),
      check.attributes = FALSE, tolerance = 0))
  }, logical(1L)))
}

rf_processed_current <- function(store) {
  if (!rf_store_has(store, "derivados/current.json")) return(NULL)
  pointer <- rf_store_json(store, "derivados/current.json")
  manifest <- rf_store_json(store, pointer$manifest_key)
  if (!identical(pointer$contract_version, "derivados_pointer_v1") ||
      !identical(manifest$contract_version, "derivados_store_v1") ||
      !identical(manifest$status, "ready") ||
      !identical(pointer$manifest_fingerprint, manifest$manifest_fingerprint)) {
    stop("Version de derivados incoherente")
  }
  list(pointer = pointer, manifest = manifest)
}

rf_processed_download <- function(store, record, cache) {
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  path <- file.path(cache, paste0(record$md5, ".", record$extension))
  if (!file.exists(path) || unname(tools::md5sum(path)) != record$md5) {
    rf_store_get(store, record$object_key, path)
  }
  if (unname(tools::md5sum(path)) != record$md5) stop("Checksum procesado incorrecto")
  path
}

rf_processed_stage_partition <- function(data, table, month, staging) {
  data <- data.table::copy(data.table::as.data.table(data))
  if ("anio_mes" %in% names(data)) data[, anio_mes := NULL]
  keys <- if (table == "assignments") c("dia", "id") else c("dia", "cluster_id")
  data.table::setorderv(data, keys)
  path <- file.path(staging, table, paste0("anio_mes=", month), "part-00000.parquet")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  arrow::write_parquet(data, path, compression = "snappy")
  reread <- data.table::as.data.table(arrow::read_parquet(path))
  if (!rf_processed_equivalent(data, reread)) {
    stop("Relectura Parquet no equivalente: ", table, "/", month)
  }
  logical_hash <- rf_processed_hash(reread)
  md5 <- unname(tools::md5sum(path))
  list(table = table, anio_mes = as.character(month),
    object_key = paste("derivados", "partitions", table,
      paste0("anio_mes=", month), paste0(logical_hash, "_", md5, ".parquet"), sep = "/"),
    row_count = nrow(reread), columns = names(reread), logical_hash = logical_hash,
    md5 = md5, extension = "parquet", staged_path = path)
}

rf_processed_stage_checkpoint <- function(checkpoint, staging) {
  path <- file.path(staging, "checkpoint.rds")
  saveRDS(checkpoint, path)
  md5 <- unname(tools::md5sum(path))
  list(object_key = paste("derivados", "checkpoints", paste0(md5, ".rds"), sep = "/"),
    md5 = md5, extension = "rds", staged_path = path)
}

rf_processed_put_record <- function(store, record, cache) {
  if (!rf_store_has(store, record$object_key)) {
    rf_store_put(store, record$object_key, record$staged_path)
  }
  rf_processed_download(store, record, cache)
  invisible(TRUE)
}

rf_processed_public_record <- function(record) {
  record[setdiff(names(record), "staged_path")]
}

rf_processed_feature_state <- function(base_files, processed_through) {
  processed_through <- data.table::as.IDate(processed_through)
  contexto_desde <- processed_through - 31L
  history_parts <- list()
  last_parts <- list()
  context_parts <- list()
  columns <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos")
  for (i in seq_along(base_files)) {
    data <- data.table::as.data.table(arrow::read_parquet(base_files[[i]],
      col_select = tidyselect::all_of(columns)))
    data[, dia := data.table::as.IDate(dia)]
    history_parts[[i]] <- data[dia < contexto_desde & n_contenedores_activos >= 1L,
      .(historia_anterior = .N), by = cluster_id]
    last_parts[[i]] <- data[dia < contexto_desde & tuvo_reclamo == TRUE,
      .(ultimo_reclamo_anterior = max(as.integer(dia))), by = cluster_id]
    context_parts[[i]] <- data[dia >= contexto_desde & dia <= processed_through]
  }
  history_parts <- data.table::rbindlist(history_parts, use.names = TRUE, fill = TRUE)
  history <- if (nrow(history_parts)) history_parts[,
    .(historia_anterior = sum(historia_anterior)), by = cluster_id] else
    data.table::data.table(cluster_id = character(), historia_anterior = integer())
  last_parts <- data.table::rbindlist(last_parts, use.names = TRUE, fill = TRUE)
  last <- if (nrow(last_parts)) last_parts[,
    .(ultimo_reclamo_anterior = max(ultimo_reclamo_anterior)), by = cluster_id] else
    data.table::data.table(cluster_id = character(), ultimo_reclamo_anterior = integer())
  context <- data.table::rbindlist(context_parts, use.names = TRUE, fill = FALSE)
  data.table::setorder(context, cluster_id, dia)
  list(processed_through = as.Date(processed_through),
    contexto_desde = as.Date(contexto_desde), base_contexto = context,
    historia_anterior = history, ultimo_anterior = last)
}

rf_processed_activate <- function(store, records, checkpoint_record,
  checkpoint, previous_version_id, staging, cache) {
  records <- records[order(vapply(records, function(x) paste(x$table, x$anio_mes), ""))]
  ids <- vapply(records, function(x) paste(x$table, x$anio_mes), "")
  if (anyDuplicated(ids)) stop("Inventario procesado con particiones duplicadas")
  seed <- list(previous_version_id, records, checkpoint_record$md5,
    as.character(checkpoint$processed_through))
  version_id <- paste0("procesado_", format(as.Date(checkpoint$processed_through), "%Y%m%d"),
    "_", substr(digest::digest(seed, algo = "sha256"), 1L, 12L))
  manifest <- list(contract_version = "derivados_store_v1", status = "ready",
    version_id = version_id, previous_version_id = previous_version_id,
    processed_through = as.character(checkpoint$processed_through),
    cutoff_policy = checkpoint$cutoff_policy, closure_status = checkpoint$closure_status,
    checkpoint = rf_processed_public_record(checkpoint_record), partitions = records)
  manifest$manifest_fingerprint <- digest::digest(manifest, algo = "sha256")
  manifest_key <- paste("derivados", "versions", version_id, "manifest.json", sep = "/")
  manifest_path <- file.path(staging, "manifest.json")
  rf_write_json(manifest, manifest_path)
  if (!rf_store_has(store, manifest_key)) rf_store_put(store, manifest_key, manifest_path)
  pointer <- list(contract_version = "derivados_pointer_v1", version_id = version_id,
    manifest_key = manifest_key, manifest_fingerprint = manifest$manifest_fingerprint)
  pointer_path <- file.path(staging, "current.json")
  rf_write_json(pointer, pointer_path)
  rf_store_put(store, "derivados/current.json", pointer_path)
  confirmed <- rf_processed_current(store)
  if (!identical(confirmed$manifest$manifest_fingerprint, manifest$manifest_fingerprint)) {
    stop("No se activo la version procesada")
  }
  invisible(list(status = "activada", version_id = version_id,
    manifest_key = manifest_key, partitions = records))
}

rf_import_processed_parquet <- function(store, source, cache) {
  if (!is.null(rf_processed_current(store))) stop("El almacen procesado ya esta inicializado")
  checkpoint <- readRDS(file.path(source, "checkpoint.rds"))
  staging <- tempfile("procesado_import_", tmpdir = cache)
  dir.create(staging, recursive = TRUE)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  records <- list()
  base_files <- character()
  index <- 0L
  for (table in rf_processed_tables()) {
    files <- list.files(file.path(source, table), pattern = "\\.parquet$",
      recursive = TRUE, full.names = TRUE)
    for (path in files) {
      match <- regmatches(path, regexpr("anio_mes=[0-9]{6}", path))
      if (!length(match) || !nzchar(match)) next
      month <- sub("anio_mes=", "", match)
      data <- data.table::as.data.table(arrow::read_parquet(path))
      index <- index + 1L
      records[[index]] <- rf_processed_stage_partition(data, table, month, staging)
      if (table == "base") base_files <- c(base_files, path)
    }
  }
  checkpoint$feature_state <- rf_processed_feature_state(base_files,
    checkpoint$processed_through)
  checkpoint_record <- rf_processed_stage_checkpoint(checkpoint, staging)
  for (record in records) rf_processed_put_record(store, record, cache)
  rf_processed_put_record(store, checkpoint_record, cache)
  public <- lapply(records, rf_processed_public_record)
  rf_processed_activate(store, public, checkpoint_record, checkpoint, NULL,
    staging, cache)
}

rf_processed_checkpoint <- function(store, current, cache) {
  path <- rf_processed_download(store, current$manifest$checkpoint, cache)
  readRDS(path)
}

rf_update_processed_partitions <- function(store, delta, cache) {
  current <- rf_processed_current(store)
  if (is.null(current)) stop("Almacen procesado sin version inicial")
  previous <- rf_processed_records(current$manifest$partitions)
  staging <- tempfile("procesado_update_", tmpdir = cache)
  dir.create(staging, recursive = TRUE)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  new_records <- list()
  target_ids <- character()
  index <- 0L
  for (table in rf_processed_tables()) {
    if (!table %in% names(delta)) next
    data <- data.table::copy(data.table::as.data.table(delta[[table]]))
    if (!nrow(data)) next
    data[, mes_particion := as.integer(format(as.Date(dia), "%Y%m"))]
    for (month in sort(unique(data$mes_particion))) {
      id <- paste(table, month)
      target_ids <- c(target_ids, id)
      old <- Filter(function(x) identical(paste(x$table, x$anio_mes), id), previous)
      existing <- if (length(old)) {
        data.table::as.data.table(arrow::read_parquet(
          rf_processed_download(store, old[[1L]], cache)))
      } else NULL
      incoming <- data[mes_particion == month]
      incoming[, mes_particion := NULL]
      if ("anio_mes" %in% names(incoming)) incoming[, anio_mes := NULL]
      if (!is.null(existing) && "dia" %in% names(existing)) {
        existing[, dia := data.table::as.IDate(dia)]
      }
      if ("dia" %in% names(incoming)) {
        incoming[, dia := data.table::as.IDate(dia)]
      }
      merged <- data.table::rbindlist(list(existing, incoming), use.names = TRUE, fill = FALSE)
      keys <- if (table == "assignments") c("dia", "id") else c("dia", "cluster_id")
      if (anyDuplicated(merged, by = keys)) stop("Claves duplicadas en ", table, "/", month)
      index <- index + 1L
      new_records[[index]] <- rf_processed_stage_partition(merged, table, month, staging)
    }
  }
  retained <- Filter(function(x) !paste(x$table, x$anio_mes) %in% target_ids, previous)
  checkpoint <- delta[setdiff(names(delta), rf_processed_tables())]
  checkpoint_record <- rf_processed_stage_checkpoint(checkpoint, staging)
  for (record in new_records) rf_processed_put_record(store, record, cache)
  rf_processed_put_record(store, checkpoint_record, cache)
  public <- c(retained, lapply(new_records, rf_processed_public_record))
  rf_processed_activate(store, public, checkpoint_record, checkpoint,
    current$manifest$version_id, staging, cache)
}
