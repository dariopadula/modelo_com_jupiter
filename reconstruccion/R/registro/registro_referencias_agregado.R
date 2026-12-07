# Registra geografia y calendario requeridos por A0/P3.

rf_aggregate_reference_manifest_contract <- function(manifest) {
  rf_fields(manifest, c("contract_version", "status", "reference_version",
    "cluster_version", "source_reference", "geography", "holidays"),
    "Referencias agregado")
  if (!identical(manifest$contract_version, "aggregate_references_v1") ||
      !identical(manifest$status, "ready")) {
    stop("Manifiesto de referencias agregado invalido")
  }
  for (item in c("geography", "holidays")) {
    rf_fields(manifest[[item]], c("object_key", "sha256"), item)
    rf_model_object_key(manifest[[item]]$object_key, paste0(item, "_key"))
    rf_sha256_text(manifest[[item]]$sha256, paste0(item, "_sha256"))
  }
  invisible(TRUE)
}

rf_read_aggregate_references <- function(store, cache) {
  pointer <- rf_store_json(store, "referencias/agregado/current.json")
  rf_fields(pointer, c("contract_version", "manifest_key", "manifest_sha256"),
    "Puntero referencias agregado")
  if (!identical(pointer$contract_version, "aggregate_references_pointer_v1")) {
    stop("Puntero de referencias agregado invalido")
  }
  manifest_path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
  rf_aggregate_reference_manifest_contract(manifest)
  geography_path <- rf_download_model_artifact(store,
    manifest$geography$object_key, manifest$geography$sha256, cache, ".parquet")
  holidays_path <- rf_download_model_artifact(store,
    manifest$holidays$object_key, manifest$holidays$sha256, cache, ".R")
  geography <- data.table::as.data.table(arrow::read_parquet(geography_path))
  required <- c("version_cluster", "cluster_id", "barrio", "segmento")
  if (length(setdiff(required, names(geography))) || !nrow(geography) ||
      anyDuplicated(geography[, .(version_cluster, cluster_id)]) ||
      any(geography$version_cluster != manifest$cluster_version)) {
    stop("Geografia del agregado incompatible")
  }
  list(pointer = pointer, manifest = manifest, geography = geography,
    holidays = rf_read_holidays_file(holidays_path))
}

rf_register_initial_aggregate_references <- function(store, admin_path,
    segment_path, holidays_path, cluster_version, source_reference, cache) {
  if (rf_store_has(store, "referencias/agregado/current.json")) {
    stop("Ya existen referencias del agregado activas")
  }
  rf_text(cluster_version, "cluster_version referencias agregado")
  rf_text(source_reference, "source_reference referencias agregado")
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  staging <- tempfile("registro_referencias_agregado_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)

  admin <- data.table::as.data.table(arrow::read_parquet(admin_path,
    col_select = c("cluster_id", "nombre_barrio_ine")))
  segment <- data.table::as.data.table(arrow::read_parquet(segment_path,
    col_select = c("cluster_id", "segmento")))
  if (!nrow(admin) || !nrow(segment) || anyDuplicated(admin$cluster_id) ||
      anyDuplicated(segment$cluster_id)) {
    stop("Fuentes geograficas del agregado invalidas")
  }
  geography <- merge(admin, segment, by = "cluster_id", all = FALSE)
  data.table::setnames(geography, "nombre_barrio_ine", "barrio")
  geography[, `:=`(version_cluster = cluster_version,
    cluster_id = as.character(cluster_id), barrio = as.character(barrio),
    segmento = as.character(segmento))]
  if (nrow(geography) != nrow(admin) || anyNA(geography[, .(barrio, segmento)])) {
    stop("Geografia del agregado incompleta")
  }
  data.table::setcolorder(geography,
    c("version_cluster", "cluster_id", "barrio", "segmento"))
  geography_path <- file.path(staging, "geography.parquet")
  arrow::write_parquet(geography, geography_path, compression = "snappy")
  holidays_path <- normalizePath(holidays_path, winslash = "/", mustWork = TRUE)
  holidays <- rf_read_holidays_file(holidays_path)

  geography_sha256 <- rf_model_file_sha256(geography_path)
  holidays_sha256 <- rf_model_file_sha256(holidays_path)
  geography_key <- paste("referencias/agregado/objects",
    paste0(geography_sha256, ".parquet"), sep = "/")
  holidays_key <- paste("referencias/agregado/objects",
    paste0(holidays_sha256, ".R"), sep = "/")
  seed <- paste(cluster_version, geography_sha256, holidays_sha256, sep = "|")
  reference_version <- paste0("aggregate_ref_", cluster_version, "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE), 1L, 12L))
  manifest <- list(contract_version = "aggregate_references_v1",
    status = "ready", reference_version = reference_version,
    cluster_version = cluster_version, source_reference = source_reference,
    geography = list(object_key = geography_key, sha256 = geography_sha256,
      row_count = nrow(geography)),
    holidays = list(object_key = holidays_key, sha256 = holidays_sha256,
      row_count = length(holidays)))
  rf_aggregate_reference_manifest_contract(manifest)
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("referencias/agregado/versions", reference_version,
    "manifest.json", sep = "/")

  for (record in list(c(key = geography_key, path = geography_path),
      c(key = holidays_key, path = holidays_path),
      c(key = manifest_key, path = manifest_path))) {
    if (!rf_store_has(store, record[["key"]])) {
      rf_store_put(store, record[["key"]], record[["path"]])
    }
  }
  pointer <- list(contract_version = "aggregate_references_pointer_v1",
    reference_version = reference_version, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "referencias/agregado/current.json", pointer_path)

  confirmed <- rf_read_aggregate_references(store, file.path(cache, "lectura"))
  invisible(list(status = "activadas",
    reference_version = confirmed$manifest$reference_version,
    cluster_version = cluster_version, clusters = nrow(geography),
    holidays = length(holidays)))
}
