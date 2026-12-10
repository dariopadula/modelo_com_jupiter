# Prueba objetos compartidos, versiones livianas, idempotencia y rollback sin red.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/publicacion/productos_app.R"))

expect_error <- function(expression) {
  stopifnot(inherits(try(force(expression), silent = TRUE), "try-error"))
}

make_source_publication <- function(path) {
  master <- data.table(
    version_cluster = "v1", cluster_id = c("a", "b"),
    barrio = c("A", "B"), cod_barrio_ine = c("1", "2"),
    x = c(573000, 574000), y = c(6139000, 6140000)
  )
  day <- as.Date("2026-10-08")
  series <- data.table(
    dia_objetivo = day,
    nivel_territorial = c("montevideo", "barrio", "barrio"),
    territorio_id = c("montevideo", "1", "2"),
    territorio_nombre = c("Montevideo", "A", "B"),
    clusters_estimados = c(1, 0.4, 0.6),
    clusters_observados = c(1L, 0L, 1L),
    clusters_evaluados = c(2L, 1L, 1L),
    escenario = "P3_compacto", split_modelo = "fuera_split",
    estado_observacion = "cerrado"
  )
  scores <- data.table::CJ(
    modelo_id = c("com_reclamo", "zl_problema"),
    cluster_id = c("a", "b")
  )
  scores[, `:=`(
    dia_objetivo = day, version_modelo = paste0(modelo_id, "_v1"),
    version_cluster = "v1", pred_prob = c(0.8, 0.2, 0.8, 0.2),
    ranking_dia = rep(1:2, 2L), percentil_riesgo = rep(c(0.5, 1), 2L),
    estado_prediccion = "generada", estado_periodo_app = "historico_cerrado",
    estado_observacion = c("cerrado", "cerrado", "pendiente_validacion",
      "pendiente_validacion"),
    tuvo_reclamo_observado = c(1L, 0L, NA_integer_, NA_integer_),
    n_reclamos_observado = c(1L, 0L, NA_integer_, NA_integer_),
    hay_zl_visita_efectiva = c(NA_integer_, NA_integer_, 1L, 0L),
    problema_zl_observado = c(NA_integer_, NA_integer_, 1L, NA_integer_),
    n_zl_problema_comparable = c(NA_integer_, NA_integer_, 1L, 0L),
    estado_observacion_zl = c("pendiente", "pendiente", "observado",
      "no_observado"),
    timestamp_ejecucion = as.POSIXct("2026-10-08 12:00:00",
      tz = "America/Montevideo"),
    n_contenedores_activos = 1L
  )]
  scores_path <- paste0(path, "_scores")
  arrow::write_dataset(scores, scores_path, format = "parquet",
    partitioning = c("dia_objetivo", "modelo_id"), compression = "zstd")
  shape <- paste0(path, "_shape.gpkg")
  writeBin(charToRaw("shape-fixture"), shape)
  package <- list(
    scores_path = scores_path, series = series, master = master,
    shape_path = shape, days_validation = as.character(day),
    provenance = list(processed_version_id = "processed_v1"),
    label = "fixture"
  )
  rf_build_app_products(package, path)

  # Dos rutas logicas con el mismo contenido deben compartir una sola clave.
  dir.create(file.path(path, "soporte"))
  stopifnot(file.copy(shape, file.path(path, "soporte", "copia.gpkg")))
  path
}

run_backend <- function(store, source, temporary) {
  source_files <- list.files(source, recursive = TRUE, full.names = TRUE)
  stopifnot(length(source_files) > 0L, all(file.exists(source_files)))
  cat("APP_SHARED_STAGE first backend=", store$backend, "\n", sep = "")
  first <- rf_publish_shared_app_version(source, store, "shared_v1")
  stopifnot(first$status == "publicada", first$objects_new > 0L,
    first$objects_total == first$objects_new)
  version_files <- rf_store_list(store, "versions/shared_v1/")
  stopifnot(identical(version_files, "versions/shared_v1/manifest.json"))

  manifest <- rf_read_app_shared_manifest(store, "shared_v1",
    file.path(temporary, "manifest_check"))$manifest
  stopifnot(any(startsWith(manifest$files$path,
    "historico/serie_historica_com/anio_mes=2026-10/")))
  duplicate_hash <- manifest$files$sha256[
    manifest$files$path %in% c(
      "referencia/barrios_mvd_23_pg.gpkg", "soporte/copia.gpkg"
    )
  ]
  stopifnot(length(duplicate_hash) == 2L,
    length(unique(duplicate_hash)) == 1L,
    length(unique(manifest$files$object_key)) == first$objects_total)

  rf_activate_shared_app_version(store, "shared_v1",
    file.path(temporary, "activate_1"))
  pinned <- rf_open_app_publication(store,
    file.path(temporary, "reader_1"))
  stopifnot(pinned$id == "shared_v1",
    identical(pinned$contract, rf_app_shared_contract()))
  detail_path <- manifest$files$path[startsWith(manifest$files$path,
    paste0("historico/detalle_cluster_dia/dia_objetivo=2026-10-08/",
      "modelo_id=com_reclamo/"))][[1L]]
  rf_fetch_app_files(pinned, detail_path)

  cat("APP_SHARED_STAGE repeat backend=", store$backend, "\n", sep = "")
  repeated <- rf_publish_shared_app_version(source, store, "shared_v1")
  stopifnot(repeated$status == "sin_cambios",
    repeated$objects_new == 0L, repeated$bytes_new == 0)

  cat("APP_SHARED_STAGE second backend=", store$backend, "\n", sep = "")
  second <- rf_publish_shared_app_version(source, store, "shared_v2")
  stopifnot(second$status == "publicada", second$objects_new == 1L,
    second$objects_reused == first$objects_total - 1L)
  expect_error(rf_activate_shared_app_version(store, "shared_v2",
    file.path(temporary, "activate_fail"), fail_before_pointer = TRUE))
  stopifnot(rf_store_json(store, "current.json")$publication_id == "shared_v1")
  rf_activate_shared_app_version(store, "shared_v2",
    file.path(temporary, "activate_2"))
  stopifnot(pinned$id == "shared_v1",
    rf_store_json(store, "current.json")$publication_id == "shared_v2")
  rf_restore_shared_app_publication(store,
    file.path(temporary, "restore"))
  stopifnot(rf_store_json(store, "current.json")$publication_id == "shared_v1")
  invisible(first)
}

run_test <- function() {
dir.create(file.path(root, "runtime"), showWarnings = FALSE)
temporary <- tempfile("shared_app_test_", tmpdir = file.path(root, "runtime"))
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
source_publication <- make_source_publication(file.path(temporary, "source"))

local_store <- list(backend = "local", root = file.path(temporary, "local"))
dir.create(local_store$root)
local_result <- run_backend(local_store, source_publication,
  file.path(temporary, "local_cache"))
cat("APP_SHARED_LOCAL_OK objects=", local_result$objects_total, "\n", sep = "")

remote_root <- file.path(temporary, "s3")
dir.create(remote_root)
ops <- list(
  list = function(bucket, prefix) {
    files <- list.files(remote_root, recursive = TRUE, full.names = FALSE)
    files[startsWith(files, prefix)]
  },
  upload = function(bucket, key, source) {
    target <- file.path(remote_root, key)
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    if (!file.copy(source, target, overwrite = TRUE)) stop("Fallo upload simulado")
  },
  download = function(bucket, key, destination) {
    if (!file.copy(file.path(remote_root, key), destination, overwrite = TRUE)) {
      stop("Fallo download simulado")
    }
  }
)
remote_store <- list(backend = "cloudera_s3", bucket = "fixture",
  prefix = "app", ops = ops)
remote_result <- run_backend(remote_store, source_publication,
  file.path(temporary, "remote_cache"))
stopifnot(local_result$objects_total == remote_result$objects_total,
  local_result$bytes_referenced == remote_result$bytes_referenced)
cat("APP_SHARED_S3_SIMULATED_OK\n")

cat("APP_SHARED_OBJECTS_OK\n")
}

run_test()
