# Prueba contrato, idempotencia, colisiones y recuperacion del archivo crudo.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
invisible(parse(file = file.path(root, "scripts/archivar_entrega.R")))
source(file.path(root, "R/configuracion/runtime_r07.R")); rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R")); rf_load_access(root)

expect_error <- function(expression) {
  stopifnot(inherits(try(force(expression), silent = TRUE), "try-error"))
}

write_fixture_delivery <- function(path, delivery_id, com_id = "com_1", zero_com = FALSE) {
  dir.create(file.path(path, "com"), recursive = TRUE)
  dir.create(file.path(path, "levante"), recursive = TRUE)

  com <- data.frame(id = character(), municipio = character(), circuito = character(),
    fecha_de_reclamo = character(), estado = character(), repetido = logical(),
    fecha_resuelto = character(), incidente = character(), latitud = numeric(),
    longitud = numeric(), tipo_de_reclamo = character(), anio = integer(), anio_mes = integer())
  if (!zero_com) {
    com <- data.frame(id = com_id, municipio = "A", circuito = "1",
      fecha_de_reclamo = "2026-01-20 12:00:00", estado = "resuelto", repetido = FALSE,
      fecha_resuelto = NA_character_, incidente = "Contenedor desbordado", latitud = -34.9,
      longitud = -56.16, tipo_de_reclamo = "Limpieza", anio = 2026L, anio_mes = 202601L)
  }
  levante_months <- c(202510L, 202511L, 202512L, 202601L)
  levante <- data.frame(levante_contenedor_id = "CONT_00001",
    levante_fecha_levante = paste0(substr(levante_months, 1L, 4L), "-",
      substr(levante_months, 5L, 6L), "-01 00:30:00"), levante_circuito = "1",
    levante_posicion_en_circuito = 1L, levante_activo = 1L,
    levante_motivo_no_levante_id = NA_integer_,
    levante_motivo_no_levante_descripcion = NA_character_,
    levante_fact = paste0(substr(levante_months, 1L, 4L), "-",
      substr(levante_months, 5L, 6L), "-01 00:30:00"),
    levante_porcentaje_llenado = 50, levante_periodo = 1,
    levante_longitud = 573000, levante_latitud = 6139000,
    anio = as.integer(substr(levante_months, 1L, 4L)), anio_mes = levante_months)

  com_path <- file.path(path, "com", "202601.parquet")
  levante_path <- file.path(path, "levante", "contexto.parquet")
  arrow::write_parquet(com, com_path)
  arrow::write_parquet(levante, levante_path)
  com_md5 <- unname(tools::md5sum(com_path))
  levante_md5 <- unname(tools::md5sum(levante_path))

  manifest <- list(contract_version = "fuentes_v2", status = "lista",
    delivery_id = delivery_id, schema_version = "fixture_v1", timezone = "America/Montevideo",
    extract_timestamp = "2026-01-21T02:00:00-03:00",
    com = list(complete_through = "2026-01-20",
      available_through_timestamp = "2026-01-21T01:00:00-03:00",
      min_event_timestamp = if (zero_com) NULL else "2026-01-20T12:00:00-03:00",
      max_event_timestamp = if (zero_com) NULL else "2026-01-20T12:00:00-03:00",
      partitions_replaced = "202601", row_count_by_partition = list(`202601` = nrow(com)),
      replacement_scope_by_partition = list(`202601` = "month_to_date"),
      objects = list(list(key = "com/202601.parquet", partitions = "202601",
        row_count = nrow(com), md5 = com_md5))),
    levante = list(complete_through = "2026-01-20",
      available_through_timestamp = "2026-01-21T01:00:00-03:00",
      min_event_timestamp = "2025-10-01T00:30:00-03:00",
      max_event_timestamp = "2026-01-01T00:30:00-03:00",
      partitions_replaced = "202601", row_count_by_partition = list(`202601` = 1L),
      replacement_scope_by_partition = list(`202601` = "month_to_date"),
      objects = list(list(key = "levante/contexto.parquet",
        partitions = as.character(levante_months), row_count = nrow(levante), md5 = levante_md5))))
  rf_write_json(manifest, file.path(path, "manifest.json"))
  invisible(manifest)
}

run_tests <- function() {
  temporary <- tempfile("t2_archive_", tmpdir = file.path(root, "runtime"))
  dir.create(temporary)
  on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
  cache <- file.path(temporary, "cache")
  local_config <- rf_config(root, env = character())

  source_a <- file.path(temporary, "source_a")
  write_fixture_delivery(source_a, "delivery_a")
  input_a <- rf_store(local_config, "input", source_a)
  delivery_a <- rf_materialize_delivery(input_a, "manifest.json", file.path(cache, "materialized_a"))
  archive_root <- file.path(temporary, "archive")
  archive_store <- rf_store(local_config, "archive", archive_root)
  unrelated <- file.path(archive_root, "ajeno.txt")
  writeLines("preservar", unrelated)
  unrelated_md5 <- unname(tools::md5sum(unrelated))

  first <- rf_archive_delivery(delivery_a, archive_store, file.path(cache, "verify"))
  before <- sort(rf_store_list(archive_store, "ingesta"))
  repeated <- rf_archive_delivery(delivery_a, archive_store, file.path(cache, "verify"))
  after <- sort(rf_store_list(archive_store, "ingesta"))
  stopifnot(first$status == "archivada", repeated$status == "sin_cambios",
    identical(before, after), unrelated_md5 == unname(tools::md5sum(unrelated)))

  source_collision <- file.path(temporary, "source_collision")
  write_fixture_delivery(source_collision, "delivery_a", com_id = "com_changed")
  collision_input <- rf_store(local_config, "input", source_collision)
  collision <- rf_materialize_delivery(collision_input, "manifest.json",
    file.path(cache, "materialized_collision"))
  expect_error(rf_archive_delivery(collision, archive_store, file.path(cache, "verify")))

  source_resume <- file.path(temporary, "source_resume")
  write_fixture_delivery(source_resume, "delivery_resume")
  resume_input <- rf_store(local_config, "input", source_resume)
  resume_delivery <- rf_materialize_delivery(resume_input, "manifest.json",
    file.path(cache, "materialized_resume"))
  expect_error(rf_archive_delivery(resume_delivery, archive_store,
    file.path(cache, "verify"), fail_before_manifest = TRUE))
  stopifnot(!rf_store_has(archive_store, "ingesta/delivery_resume/manifest.json"))
  resumed <- rf_archive_delivery(resume_delivery, archive_store, file.path(cache, "verify"))
  stopifnot(resumed$status == "archivada")

  source_zero <- file.path(temporary, "source_zero")
  write_fixture_delivery(source_zero, "delivery_zero", zero_com = TRUE)
  zero_input <- rf_store(local_config, "input", source_zero)
  zero_delivery <- rf_materialize_delivery(zero_input, "manifest.json",
    file.path(cache, "materialized_zero"))
  stopifnot(rf_archive_delivery(zero_delivery, archive_store,
    file.path(cache, "verify"))$status == "archivada")

  bad_delivery <- delivery_a
  bad_objects <- rf_delivery_objects(bad_delivery$manifest$com)
  bad_objects[[1L]]$md5 <- NULL
  bad_delivery$manifest$com$objects <- bad_objects
  expect_error(rf_archive_delivery(bad_delivery, archive_store, file.path(cache, "verify")))

  complete_item <- list(partitions_replaced = "202512", complete_through = "2025-12-31",
    available_through_timestamp = "2026-01-01T01:00:00-03:00",
    row_count_by_partition = list(`202512` = 1L),
    replacement_scope_by_partition = list(`202512` = "complete"))
  complete_coverage <- rf_archive_family_coverage(complete_item, "com")[[1L]]
  stopifnot(complete_coverage$coverage_from == "2025-12-01T00:00:00-03:00",
    complete_coverage$coverage_through == "2025-12-31T23:59:59-03:00")
  bad_complete <- complete_item
  bad_complete$complete_through <- "2025-12-30"
  expect_error(rf_archive_family_coverage(bad_complete, "com"))

  remote_root <- file.path(temporary, "s3_fixture")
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
  remote_env <- c(PIPELINE_STORAGE_BACKEND = "cloudera_s3",
    PIPELINE_S3_BUCKET = "fixture-bucket", PIPELINE_PROCESADO_S3_PREFIX = "almacen",
    PIPELINE_S3_PREFIX = "pipeline")
  remote_config <- rf_config(root, env = remote_env)
  remote_store <- rf_store(remote_config, "archive", "", ops)
  source_remote <- file.path(temporary, "source_remote")
  write_fixture_delivery(source_remote, "delivery_remote")
  remote_input <- rf_store(local_config, "input", source_remote)
  remote_delivery <- rf_materialize_delivery(remote_input, "manifest.json",
    file.path(cache, "materialized_remote"))
  remote_result <- rf_archive_delivery(remote_delivery, remote_store, file.path(cache, "verify_remote"))
  remote_repeat <- rf_archive_delivery(remote_delivery, remote_store, file.path(cache, "verify_remote"))
  stopifnot(remote_result$status == "archivada", remote_repeat$status == "sin_cambios")

  cat("T2_ARCHIVO_CRUDOS_OK: idempotencia, colision, recuperacion, cero y S3 simulado\n")
}

run_tests()
