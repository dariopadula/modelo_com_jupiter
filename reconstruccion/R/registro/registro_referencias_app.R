# Registra maestro de clusters y mapa requeridos por la app.

rf_app_reference_manifest_contract <- function(manifest) {
  rf_fields(manifest, c("contract_version", "status", "reference_version",
    "cluster_version", "source_reference", "master", "shape"),
    "Referencias app")
  if (!identical(manifest$contract_version, "app_references_v1") ||
      !identical(manifest$status, "ready")) {
    stop("Manifiesto de referencias app invalido")
  }
  for (item in c("master", "shape")) {
    rf_fields(manifest[[item]], c("object_key", "sha256"), item)
    rf_model_object_key(manifest[[item]]$object_key, paste0(item, "_key"))
    rf_sha256_text(manifest[[item]]$sha256, paste0(item, "_sha256"))
  }
  invisible(TRUE)
}

rf_read_app_references <- function(store, cache) {
  pointer <- rf_store_json(store, "referencias/app/current.json")
  rf_fields(pointer, c("contract_version", "manifest_key", "manifest_sha256"),
    "Puntero referencias app")
  if (!identical(pointer$contract_version, "app_references_pointer_v1")) {
    stop("Puntero referencias app invalido")
  }
  manifest_path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
  rf_app_reference_manifest_contract(manifest)
  master_path <- rf_download_model_artifact(store, manifest$master$object_key,
    manifest$master$sha256, cache, ".parquet")
  shape_path <- rf_download_model_artifact(store, manifest$shape$object_key,
    manifest$shape$sha256, cache, ".gpkg")
  master <- data.table::as.data.table(arrow::read_parquet(master_path))
  required <- c("version_cluster", "cluster_id", "barrio",
    "cod_barrio_ine", "x", "y")
  if (length(setdiff(required, names(master))) || !nrow(master) ||
      anyDuplicated(master$cluster_id) ||
      any(master$version_cluster != manifest$cluster_version)) {
    stop("Maestro de referencias app incompatible")
  }
  list(pointer = pointer, manifest = manifest, master = master,
    shape_path = shape_path)
}

rf_register_initial_app_references <- function(store, package_path, shape_path,
    source_reference, cache) {
  if (rf_store_has(store, "referencias/app/current.json")) {
    stop("Ya existen referencias app activas")
  }
  rf_text(source_reference, "source_reference app")
  package <- readRDS(package_path)
  master <- data.table::as.data.table(package$master)
  required <- c("version_cluster", "cluster_id", "barrio",
    "cod_barrio_ine", "x", "y")
  if (length(setdiff(required, names(master))) || !nrow(master) ||
      anyDuplicated(master$cluster_id) ||
      data.table::uniqueN(master$version_cluster) != 1L ||
      any(!is.finite(master$x) | !is.finite(master$y))) {
    stop("Maestro app inicial incompatible")
  }
  shape_path <- normalizePath(shape_path, winslash = "/", mustWork = TRUE)
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  staging <- tempfile("registro_referencias_app_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  master_path <- file.path(staging, "master.parquet")
  arrow::write_parquet(master, master_path, compression = "snappy")
  master_sha256 <- rf_model_file_sha256(master_path)
  shape_sha256 <- rf_model_file_sha256(shape_path)
  master_key <- paste("referencias/app/objects",
    paste0(master_sha256, ".parquet"), sep = "/")
  shape_key <- paste("referencias/app/objects",
    paste0(shape_sha256, ".gpkg"), sep = "/")
  cluster_version <- unique(master$version_cluster)
  seed <- paste(cluster_version, master_sha256, shape_sha256, sep = "|")
  reference_version <- paste0("app_ref_", cluster_version, "_",
    substr(digest::digest(seed, algo = "sha256", serialize = FALSE), 1L, 12L))
  manifest <- list(contract_version = "app_references_v1", status = "ready",
    reference_version = reference_version, cluster_version = cluster_version,
    source_reference = source_reference,
    master = list(object_key = master_key, sha256 = master_sha256,
      row_count = nrow(master)),
    shape = list(object_key = shape_key, sha256 = shape_sha256))
  rf_app_reference_manifest_contract(manifest)
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("referencias/app/versions", reference_version,
    "manifest.json", sep = "/")
  for (record in list(c(key = master_key, path = master_path),
      c(key = shape_key, path = shape_path),
      c(key = manifest_key, path = manifest_path))) {
    if (!rf_store_has(store, record[["key"]])) {
      rf_store_put(store, record[["key"]], record[["path"]])
    }
  }
  pointer <- list(contract_version = "app_references_pointer_v1",
    reference_version = reference_version, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "referencias/app/current.json", pointer_path)
  confirmed <- rf_read_app_references(store, file.path(cache, "lectura"))
  invisible(list(status = "activadas",
    reference_version = confirmed$manifest$reference_version,
    cluster_version = cluster_version, clusters = nrow(master)))
}
