# Registra la referencia espacial usada para asignaciones y features.

rf_pipeline_reference_contract <- function(manifest) {
  rf_fields(manifest, c("contract_version", "status", "reference_version",
    "cluster_version", "source_reference", "members"),
    "Referencia pipeline")
  if (!identical(manifest$contract_version, "pipeline_reference_v1") ||
      !identical(manifest$status, "ready")) {
    stop("Manifiesto de referencia pipeline invalido")
  }
  rf_fields(manifest$members, c("object_key", "sha256", "row_count"),
    "Miembros de clusters")
  rf_model_object_key(manifest$members$object_key, "members_key")
  rf_sha256_text(manifest$members$sha256, "members_sha256")
  invisible(TRUE)
}

rf_read_pipeline_reference <- function(store, cache) {
  pointer <- rf_store_json(store, "referencias/pipeline/current.json")
  rf_fields(pointer, c("contract_version", "manifest_key", "manifest_sha256"),
    "Puntero referencia pipeline")
  if (!identical(pointer$contract_version, "pipeline_reference_pointer_v1")) {
    stop("Puntero de referencia pipeline invalido")
  }
  manifest_path <- rf_download_model_artifact(store, pointer$manifest_key,
    pointer$manifest_sha256, cache, ".json")
  manifest <- jsonlite::read_json(manifest_path, simplifyVector = TRUE)
  rf_pipeline_reference_contract(manifest)
  members_path <- rf_download_model_artifact(store,
    manifest$members$object_key, manifest$members$sha256, cache, ".parquet")
  members <- data.table::as.data.table(arrow::read_parquet(members_path))
  required <- c("version_cluster", "cluster_id", "punto_ref_id", "x", "y")
  if (length(setdiff(required, names(members))) || !nrow(members) ||
      any(members$version_cluster != manifest$cluster_version)) {
    stop("Referencia espacial pipeline incompatible")
  }
  list(pointer = pointer, manifest = manifest, members = members,
    members_path = members_path)
}

rf_register_initial_pipeline_reference <- function(store, members_path,
    source_reference, cache) {
  if (rf_store_has(store, "referencias/pipeline/current.json")) {
    stop("Ya existe una referencia pipeline activa")
  }
  rf_text(source_reference, "source_reference pipeline")
  members_path <- normalizePath(members_path, winslash = "/", mustWork = TRUE)
  members <- data.table::as.data.table(arrow::read_parquet(members_path))
  if (!"version_cluster" %in% names(members)) {
    match <- regmatches(members_path,
      regexpr("version_cluster=[^/]+", members_path))
    if (!length(match) || !nzchar(match)) {
      stop("Referencia espacial pipeline sin version_cluster")
    }
    members[, version_cluster := sub("^version_cluster=", "", match)]
  }
  required <- c("version_cluster", "cluster_id", "punto_ref_id", "x", "y")
  if (length(setdiff(required, names(members))) || !nrow(members) ||
      data.table::uniqueN(members$version_cluster) != 1L ||
      anyNA(members[, .(cluster_id, punto_ref_id, x, y)])) {
    stop("Referencia espacial pipeline invalida")
  }
  cluster_version <- unique(as.character(members$version_cluster))
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  staging <- tempfile("registro_referencia_pipeline_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  normalized_path <- file.path(staging, "members.parquet")
  arrow::write_parquet(members, normalized_path, compression = "snappy")
  sha256 <- rf_model_file_sha256(normalized_path)
  object_key <- paste("referencias/pipeline/objects",
    paste0(sha256, ".parquet"), sep = "/")
  reference_version <- paste0("pipeline_ref_", cluster_version, "_",
    substr(sha256, 1L, 12L))
  manifest <- list(contract_version = "pipeline_reference_v1",
    status = "ready", reference_version = reference_version,
    cluster_version = cluster_version, source_reference = source_reference,
    members = list(object_key = object_key, sha256 = sha256,
      row_count = nrow(members)))
  rf_pipeline_reference_contract(manifest)
  manifest_path <- rf_write_json(manifest, file.path(staging, "manifest.json"))
  manifest_sha256 <- rf_model_file_sha256(manifest_path)
  manifest_key <- paste("referencias/pipeline/versions", reference_version,
    "manifest.json", sep = "/")
  if (!rf_store_has(store, object_key)) {
    rf_store_put(store, object_key, normalized_path)
  }
  if (!rf_store_has(store, manifest_key)) {
    rf_store_put(store, manifest_key, manifest_path)
  }
  pointer <- list(contract_version = "pipeline_reference_pointer_v1",
    reference_version = reference_version, manifest_key = manifest_key,
    manifest_sha256 = manifest_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "referencias/pipeline/current.json", pointer_path)
  confirmed <- rf_read_pipeline_reference(store, file.path(cache, "lectura"))
  invisible(list(status = "activada",
    reference_version = confirmed$manifest$reference_version,
    cluster_version = cluster_version, rows = nrow(members)))
}
