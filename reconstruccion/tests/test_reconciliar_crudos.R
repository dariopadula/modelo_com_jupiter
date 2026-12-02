# Prueba reconciliacion versionada, intervalos, preservacion e interrupciones.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R")); rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R")); rf_load_access(root)

expect_error <- function(expression) {
  stopifnot(inherits(try(force(expression), silent = TRUE), "try-error"))
}

month_context <- function(month) {
  start <- as.Date(paste0(month, "01"), "%Y%m%d") - 90L
  finish <- as.Date(paste0(month, "01"), "%Y%m%d")
  format(seq(as.Date(format(start, "%Y-%m-01")), finish, by = "month"), "%Y%m")
}

empty_com <- function() {
  data.frame(id = character(), municipio = character(), circuito = character(),
    fecha_de_reclamo = character(), estado = character(), repetido = logical(),
    fecha_resuelto = character(), incidente = character(), latitud = numeric(),
    longitud = numeric(), tipo_de_reclamo = character(), anio = integer(), anio_mes = integer())
}

com_rows <- function(ids, timestamps, month) {
  if (!length(ids)) return(empty_com())
  data.frame(id = ids, municipio = "A", circuito = "1", fecha_de_reclamo = timestamps,
    estado = "resuelto", repetido = FALSE, fecha_resuelto = NA_character_,
    incidente = "Contenedor desbordado", latitud = -34.9, longitud = -56.16,
    tipo_de_reclamo = "Limpieza", anio = as.integer(substr(month, 1L, 4L)),
    anio_mes = as.integer(month))
}

write_delivery <- function(path, delivery_id, month, com, target_levante_times,
  available, complete_through, extract_timestamp, scope = "month_to_date") {
  dir.create(file.path(path, "com"), recursive = TRUE)
  dir.create(file.path(path, "levante"), recursive = TRUE)
  context <- month_context(month)
  context_times <- paste0(substr(context, 1L, 4L), "-", substr(context, 5L, 6L),
    "-01 00:30:00")
  target_rows <- data.frame(month = month, timestamp = target_levante_times)
  context_rows <- data.frame(month = context[context != month],
    timestamp = context_times[context != month])
  levante_source <- rbind(context_rows, target_rows)
  levante <- data.frame(levante_contenedor_id = paste0("CONT_", seq_len(nrow(levante_source))),
    levante_fecha_levante = levante_source$timestamp, levante_circuito = "1",
    levante_posicion_en_circuito = 1L, levante_activo = 1L,
    levante_motivo_no_levante_id = NA_integer_,
    levante_motivo_no_levante_descripcion = NA_character_,
    levante_fact = levante_source$timestamp, levante_porcentaje_llenado = 50,
    levante_periodo = 1, levante_longitud = 573000, levante_latitud = 6139000,
    anio = as.integer(substr(levante_source$month, 1L, 4L)),
    anio_mes = as.integer(levante_source$month))

  com_path <- file.path(path, "com", paste0(month, ".parquet"))
  levante_path <- file.path(path, "levante", "contexto.parquet")
  arrow::write_parquet(com, com_path)
  arrow::write_parquet(levante, levante_path)
  com_md5 <- unname(tools::md5sum(com_path))
  levante_md5 <- unname(tools::md5sum(levante_path))
  levante_target_count <- sum(levante$anio_mes == as.integer(month))

  manifest <- list(contract_version = "fuentes_v2", status = "lista",
    delivery_id = delivery_id, schema_version = "fixture_v1", timezone = "America/Montevideo",
    extract_timestamp = extract_timestamp,
    com = list(complete_through = complete_through,
      available_through_timestamp = available,
      min_event_timestamp = if (nrow(com)) paste0(com$fecha_de_reclamo[[1L]], "-03:00") else NULL,
      max_event_timestamp = if (nrow(com)) paste0(com$fecha_de_reclamo[[nrow(com)]], "-03:00") else NULL,
      partitions_replaced = month,
      row_count_by_partition = stats::setNames(list(nrow(com)), month),
      replacement_scope_by_partition = stats::setNames(list(scope), month),
      objects = list(list(key = paste0("com/", month, ".parquet"), partitions = month,
        row_count = nrow(com), md5 = com_md5))),
    levante = list(complete_through = complete_through,
      available_through_timestamp = available,
      min_event_timestamp = paste0(min(levante$levante_fact), "-03:00"),
      max_event_timestamp = paste0(max(levante$levante_fact), "-03:00"),
      partitions_replaced = month,
      row_count_by_partition = stats::setNames(list(levante_target_count), month),
      replacement_scope_by_partition = stats::setNames(list(scope), month),
      objects = list(list(key = "levante/contexto.parquet", partitions = context,
        row_count = nrow(levante), md5 = levante_md5))))
  rf_write_json(manifest, file.path(path, "manifest.json"))
}

archive_fixture <- function(source, store, cache) {
  input <- rf_store(rf_config(root, env = character()), "input", source)
  delivery <- rf_materialize_delivery(input, "manifest.json", file.path(cache, "materialized"))
  rf_archive_delivery(delivery, store, file.path(cache, "archive_verify"))
}

read_current_partition <- function(store, family, month, cache) {
  current <- rf_raw_current(store)
  records <- rf_raw_records(current$manifest$partitions)
  selected <- Filter(function(record) identical(record$family, family) &&
    identical(as.character(record$anio_mes), month), records)
  stopifnot(length(selected) == 1L)
  rf_raw_existing_partition(store, selected[[1L]], cache)
}

run_tests <- function() {
  temporary <- tempfile("t2_reconcile_", tmpdir = file.path(root, "runtime"))
  dir.create(temporary)
  on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
  config <- rf_config(root, env = character())
  store <- rf_store(config, "archive", file.path(temporary, "store"))
  cache <- file.path(temporary, "cache")

  initial_source <- file.path(temporary, "initial")
  write_delivery(initial_source, "initial", "202601",
    com_rows(c("jan_10", "jan_20"), c("2026-01-10 12:00:00", "2026-01-20 12:00:00"), "202601"),
    c("2026-01-10 00:30:00", "2026-01-20 00:30:00"),
    "2026-01-21T01:00:00-03:00", "2026-01-20", "2026-01-21T02:00:00-03:00")
  archive_fixture(initial_source, store, file.path(cache, "initial"))
  initial <- rf_reconcile_raw_delivery(store, "initial", file.path(cache, "reconcile"))
  repeated <- rf_reconcile_raw_delivery(store, "initial", file.path(cache, "reconcile"))
  stopifnot(initial$status == "reconciliada", repeated$status == "sin_cambios")

  january_before <- read_current_partition(store, "com", "202601", file.path(cache, "read"))
  stopifnot(identical(sort(january_before$id), c("jan_10", "jan_20")))

  correction_source <- file.path(temporary, "correction")
  write_delivery(correction_source, "correction", "202601",
    com_rows("jan_10_corrected", "2026-01-10 12:00:00", "202601"),
    "2026-01-10 00:30:00", "2026-01-15T01:00:00-03:00", "2026-01-14",
    "2026-01-22T02:00:00-03:00")
  archive_fixture(correction_source, store, file.path(cache, "correction"))
  corrected <- rf_reconcile_raw_delivery(store, "correction", file.path(cache, "reconcile"))
  january_after <- read_current_partition(store, "com", "202601", file.path(cache, "read"))
  stopifnot(corrected$status == "reconciliada",
    identical(sort(january_after$id), c("jan_10_corrected", "jan_20")))

  february_source <- file.path(temporary, "february")
  write_delivery(february_source, "february", "202602",
    com_rows("feb_05", "2026-02-05 12:00:00", "202602"),
    "2026-02-05 00:30:00", "2026-02-10T01:00:00-03:00", "2026-02-09",
    "2026-02-10T02:00:00-03:00")
  archive_fixture(february_source, store, file.path(cache, "february"))
  february <- rf_reconcile_raw_delivery(store, "february", file.path(cache, "reconcile"))
  january_preserved <- read_current_partition(store, "com", "202601", file.path(cache, "read"))
  february_current <- read_current_partition(store, "com", "202602", file.path(cache, "read"))
  stopifnot(february$status == "reconciliada",
    identical(sort(january_preserved$id), c("jan_10_corrected", "jan_20")),
    identical(february_current$id, "feb_05"))

  old_source <- file.path(temporary, "old")
  write_delivery(old_source, "old_revision", "202601",
    com_rows("old", "2026-01-05 12:00:00", "202601"), "2026-01-05 00:30:00",
    "2026-01-06T01:00:00-03:00", "2026-01-05", "2026-01-20T02:00:00-03:00")
  archive_fixture(old_source, store, file.path(cache, "old"))
  expect_error(rf_reconcile_raw_delivery(store, "old_revision", file.path(cache, "reconcile")))

  march_source <- file.path(temporary, "march")
  write_delivery(march_source, "march_zero", "202603", empty_com(),
    "2026-03-05 00:30:00", "2026-03-10T01:00:00-03:00", "2026-03-09",
    "2026-03-10T02:00:00-03:00")
  archive_fixture(march_source, store, file.path(cache, "march"))
  march <- rf_reconcile_raw_delivery(store, "march_zero", file.path(cache, "reconcile"))
  march_current <- read_current_partition(store, "com", "202603", file.path(cache, "read"))
  stopifnot(march$status == "reconciliada", nrow(march_current) == 0L)

  april_source <- file.path(temporary, "april")
  write_delivery(april_source, "april", "202604",
    com_rows("apr_05", "2026-04-05 12:00:00", "202604"),
    "2026-04-05 00:30:00", "2026-04-10T01:00:00-03:00", "2026-04-09",
    "2026-04-10T02:00:00-03:00")
  archive_fixture(april_source, store, file.path(cache, "april"))
  before_failure <- rf_raw_current(store)$manifest$version_id
  expect_error(rf_reconcile_raw_delivery(store, "april", file.path(cache, "reconcile"),
    fail_at = "after_manifest"))
  stopifnot(identical(rf_raw_current(store)$manifest$version_id, before_failure))
  april <- rf_reconcile_raw_delivery(store, "april", file.path(cache, "reconcile"))
  stopifnot(april$status == "reconciliada")

  may_source <- file.path(temporary, "may")
  write_delivery(may_source, "may_complete", "202605",
    com_rows("may_05", "2026-05-05 12:00:00", "202605"),
    "2026-05-05 00:30:00", "2026-06-01T01:00:00-03:00", "2026-05-31",
    "2026-06-01T02:00:00-03:00", scope = "complete")
  archive_fixture(may_source, store, file.path(cache, "may"))
  may <- rf_reconcile_raw_delivery(store, "may_complete", file.path(cache, "reconcile"))
  may_current <- read_current_partition(store, "com", "202605", file.path(cache, "read"))
  stopifnot(may$status == "reconciliada", identical(may_current$id, "may_05"))

  # La misma carga inicial produce inventarios logicos iguales en local y S3 simulado.
  remote_root <- file.path(temporary, "s3")
  dir.create(remote_root)
  ops <- list(
    list = function(bucket, prefix) {
      files <- list.files(remote_root, recursive = TRUE, full.names = FALSE)
      files[startsWith(files, prefix)]
    },
    upload = function(bucket, key, source) {
      destination <- file.path(remote_root, key)
      dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
      stopifnot(file.copy(source, destination, overwrite = TRUE))
    },
    download = function(bucket, key, destination) {
      stopifnot(file.copy(file.path(remote_root, key), destination, overwrite = TRUE))
    })
  remote_config <- rf_config(root, env = c(PIPELINE_STORAGE_BACKEND = "cloudera_s3",
    PIPELINE_S3_BUCKET = "fixture", PIPELINE_PROCESADO_S3_PREFIX = "almacen"))
  remote_store <- rf_store(remote_config, "archive", "", ops)
  local_compare <- rf_store(config, "archive", file.path(temporary, "local_compare"))
  initial_input <- rf_store(config, "input", initial_source)
  materialized <- rf_materialize_delivery(initial_input, "manifest.json",
    file.path(cache, "comparison_materialized"))
  rf_archive_delivery(materialized, local_compare, file.path(cache, "comparison_local"))
  rf_archive_delivery(materialized, remote_store, file.path(cache, "comparison_remote"))
  local_result <- rf_reconcile_raw_delivery(local_compare, "initial",
    file.path(cache, "comparison_local_reconcile"))
  remote_result <- rf_reconcile_raw_delivery(remote_store, "initial",
    file.path(cache, "comparison_remote_reconcile"))
  local_hashes <- sort(vapply(local_result$partitions, function(record) record$logical_hash, character(1)))
  remote_hashes <- sort(vapply(remote_result$partitions, function(record) record$logical_hash, character(1)))
  stopifnot(identical(local_hashes, remote_hashes))

  cat("T2_RECONCILIACION_CRUDOS_OK: intervalos, mes completo, fallos y S3 simulado\n")
}

run_tests()
