# Registra territorio y calendario requeridos por el scoring ZL.

rf_zl_reference_columns <- function() {
  c("cluster_id", "porc_nbi_segmento", "porc_asentamiento_nbi_segmento",
    "porc_vivienda_inadecuada_segmento", "densidad_pob_km2",
    "cluster_multisegmento", "pct_posiciones_segmento_principal")
}

rf_read_holidays_file <- function(path) {
  environment <- new.env(parent = baseenv())
  sys.source(path, envir = environment)
  if (!exists("diasDesc", envir = environment, inherits = FALSE)) {
    stop("El calendario no define diasDesc")
  }
  days <- as.Date(get("diasDesc", envir = environment, inherits = FALSE))
  if (!length(days) || anyNA(days) || anyDuplicated(days)) {
    stop("Calendario de feriados invalido")
  }
  sort(days)
}

rf_zl_reference_manifest_contract <- function(manifest) {
  rf_fields(manifest, c("contract_version", "status", "reference_version",
    "cluster_version", "source_reference", "segment", "holidays"),
    "Referencias ZL")
  if (!identical(manifest$contract_version, "zl_references_v1") ||
      !identical(manifest$status, "ready")) {
    stop("Manifiesto de referencias ZL invalido")
  }
  for (item in c("segment", "holidays")) {
    rf_fields(manifest[[item]], c("object_key", "sha256"), item)
    rf_model_object_key(manifest[[item]]$object_key, paste0(item, "_key"))
    rf_sha256_text(manifest[[item]]$sha256, paste0(item, "_sha256"))
  }
  invisible(TRUE)
}

rf_read_zl_references <- function(store, cache) {
  pointer <- rf_store_json(store, "referencias/zona_limpia/current.json")
  rf_fields(pointer, c("contract_version", "manifest_key", "manifest_sha256"),
    "Puntero referencias ZL")
  if (!identical(pointer$contract_version, "zl_references_pointer_v1")) {
    stop("Puntero de referencias ZL invalido")
  }
  manifest_path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
  rf_zl_reference_manifest_contract(manifest)
  segment_path <- rf_download_model_artifact(store,
    manifest$segment$object_key, manifest$segment$sha256, cache, ".parquet")
  holidays_path <- rf_download_model_artifact(store,
    manifest$holidays$object_key, manifest$holidays$sha256, cache, ".R")
  segment <- data.table::as.data.table(arrow::read_parquet(segment_path))
  missing <- setdiff(rf_zl_reference_columns(), names(segment))
  if (length(missing) || !nrow(segment) || anyDuplicated(segment$cluster_id)) {
    stop("Referencia territorial ZL incompatible")
  }
  segment[, version_cluster := manifest$cluster_version]
  list(pointer = pointer, manifest = manifest, segment = segment,
    holidays = rf_read_holidays_file(holidays_path))
}

rf_register_initial_zl_references <- function(store, segment_path,
    holidays_path, cluster_version, source_reference, cache) {
  if (rf_store_has(store, "referencias/zona_limpia/current.json")) {
    stop("Ya existen referencias ZL activas")
  }
  rf_text(cluster_version, "cluster_version referencias ZL")
  rf_text(source_reference, "source_reference referencias ZL")
  segment_path <- normalizePath(segment_path, winslash = "/", mustWork = TRUE)
  holidays_path <- normalizePath(holidays_path, winslash = "/", mustWork = TRUE)
  segment <- data.table::as.data.table(arrow::read_parquet(segment_path))
  missing <- setdiff(rf_zl_reference_columns(), names(segment))
  if (length(missing) || !nrow(segment) || anyDuplicated(segment$cluster_id)) {
    stop("Referencia territorial ZL incompatible")
  }
  holidays <- rf_read_holidays_file(holidays_path)
  segment_sha256 <- rf_model_file_sha256(segment_path)
  holidays_sha256 <- rf_model_file_sha256(holidays_path)
  segment_key <- paste("referencias/zona_limpia/objects",
    paste0(segment_sha256, ".parquet"), sep = "/")
  holidays_key <- paste("referencias/zona_limpia/objects",
    paste0(holidays_sha256, ".R"), sep = "/")
  seed <- paste(cluster_version, segment_sha256, holidays_sha256, sep = "|")
  reference_version <- paste0("zl_ref_", cluster_version, "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE), 1L, 12L))
  manifest <- list(contract_version = "zl_references_v1", status = "ready",
    reference_version = reference_version, cluster_version = cluster_version,
    source_reference = source_reference,
    segment = list(object_key = segment_key, sha256 = segment_sha256,
      row_count = nrow(segment)),
    holidays = list(object_key = holidays_key, sha256 = holidays_sha256,
      row_count = length(holidays)))
  rf_zl_reference_manifest_contract(manifest)
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  staging <- tempfile("registro_referencias_zl_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("referencias/zona_limpia/versions", reference_version,
    "manifest.json", sep = "/")
  for (record in list(c(key = segment_key, path = segment_path),
      c(key = holidays_key, path = holidays_path))) {
    if (!rf_store_has(store, record[["key"]])) {
      rf_store_put(store, record[["key"]], record[["path"]])
    }
  }
  if (!rf_store_has(store, manifest_key)) {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(contract_version = "zl_references_pointer_v1",
    reference_version = reference_version, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "referencias/zona_limpia/current.json", pointer_path)
  confirmed <- rf_read_zl_references(store, file.path(cache, "lectura"))
  if (!identical(confirmed$manifest$reference_version, reference_version)) {
    stop("No se activaron las referencias ZL")
  }
  invisible(list(status = "activadas", reference_version = reference_version,
    cluster_version = cluster_version, clusters = nrow(segment),
    holidays = length(holidays)))
}
