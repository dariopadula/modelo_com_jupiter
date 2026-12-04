# Valida el puntero y descriptor del modelo COM activo sin cargar el bundle.

rf_sha256_text <- function(value, label) {
  if (!is.character(value) || length(value) != 1L || is.na(value) ||
      !grepl("^[0-9a-f]{64}$", value)) {
    stop("SHA-256 invalido: ", label)
  }
  invisible(TRUE)
}

rf_model_object_key <- function(value, label) {
  rf_text(value, label)
  parts <- strsplit(gsub("\\\\", "/", value), "/", fixed = TRUE)[[1L]]
  if (grepl("^/|\\\\", value) || any(parts %in% c("", ".", ".."))) {
    stop("Ruta de modelo insegura: ", label)
  }
  invisible(TRUE)
}

rf_active_com_model <- function(pointer, descriptor, descriptor_sha256) {
  rf_fields(pointer,
    c("contract_version", "model_id", "descriptor_key", "descriptor_sha256"),
    "Puntero de modelo")
  if (!identical(pointer$contract_version, "rf_active_model_pointer_v1")) {
    stop("Version de puntero de modelo invalida")
  }
  rf_text(pointer$model_id, "model_id")
  rf_model_object_key(pointer$descriptor_key, "descriptor_key")
  rf_sha256_text(pointer$descriptor_sha256, "descriptor_sha256")
  rf_sha256_text(descriptor_sha256, "descriptor descargado")
  if (!identical(pointer$descriptor_sha256, descriptor_sha256)) {
    stop("Descriptor de modelo no coincide con el puntero")
  }

  rf_model_contract(descriptor)
  rf_fields(descriptor,
    c("bundle_key", "bundle_sha256", "status", "activated_at"),
    "Modelo activo")
  if (!identical(pointer$model_id, descriptor$model_id) ||
      !identical(descriptor$model_id, "com_reclamo") ||
      !identical(descriptor$adapter, "com_logistico") ||
      !identical(descriptor$unit, "cluster_dia") ||
      !identical(descriptor$status, "activo")) {
    stop("Descriptor no corresponde al modelo COM activo")
  }
  rf_model_object_key(descriptor$bundle_key, "bundle_key")
  rf_sha256_text(descriptor$bundle_sha256, "bundle_sha256")
  rf_text(descriptor$activated_at, "activated_at")
  if (!grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$",
      descriptor$activated_at)) {
    stop("Fecha de activacion de modelo invalida")
  }
  invisible(descriptor)
}

rf_model_file_sha256 <- function(path) {
  if (!file.exists(path) || dir.exists(path)) stop("Artefacto de modelo ausente")
  size <- file.info(path)$size
  connection <- file(path, open = "rb")
  on.exit(close(connection), add = TRUE)
  bytes <- readBin(connection, what = "raw", n = size)
  unname(digest::digest(bytes, algo = "sha256", serialize = FALSE))
}

rf_download_model_artifact <- function(store, key, expected_sha256, cache,
                                       extension) {
  rf_sha256_text(expected_sha256, "hash esperado")
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)
  destination <- file.path(cache, paste0(expected_sha256, extension))
  if (file.exists(destination) &&
      identical(rf_model_file_sha256(destination), expected_sha256)) {
    return(destination)
  }
  temporary <- tempfile("modelo_", tmpdir = cache, fileext = extension)
  on.exit(unlink(temporary), add = TRUE)
  rf_store_get(store, key, temporary)
  temporary <- normalizePath(temporary, winslash = "/", mustWork = TRUE)
  if (!identical(rf_model_file_sha256(temporary), expected_sha256)) {
    stop("Checksum de artefacto de modelo incorrecto: ", key)
  }
  if (file.exists(destination) && unlink(destination) != 0L) {
    stop("No se pudo reemplazar el artefacto invalido en cache")
  }
  if (!file.rename(temporary, destination)) {
    stop("No se pudo activar el artefacto en cache")
  }
  destination
}

# Lee el modelo fijado por modelos/com/current.json y devuelve una copia en
# memoria con identidad explicita. No puntua ni modifica el almacen.
rf_read_active_com_model <- function(store, cache) {
  pointer <- rf_store_json(store, "modelos/com/current.json")
  descriptor_path <- rf_download_model_artifact(store, pointer$descriptor_key,
    pointer$descriptor_sha256, cache, ".json")
  descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
  descriptor <- jsonlite::read_json(descriptor_path, simplifyVector = TRUE)
  rf_active_com_model(pointer, descriptor, descriptor_sha256)

  bundle_path <- rf_download_model_artifact(store, descriptor$bundle_key,
    descriptor$bundle_sha256, cache, ".rds")
  bundle <- readRDS(bundle_path)
  required <- c("version_cluster", "rezago_reclamos_dias", "features_modelo",
    "prep", "coeficientes_prediccion")
  if (!is.list(bundle) || !all(required %in% names(bundle)) ||
      !identical(bundle$version_cluster, descriptor$cluster_version) ||
      !identical(as.integer(bundle$rezago_reclamos_dias), 2L) ||
      !identical(as.character(bundle$features_modelo),
        as.character(descriptor$features))) {
    stop("Bundle COM incompatible con su descriptor activo")
  }
  bundle$model_id <- descriptor$model_id
  bundle$model_version <- descriptor$model_version
  list(pointer = pointer, descriptor = descriptor, bundle = bundle,
    bundle_path = bundle_path)
}

# Valida el puntero y descriptor del modelo Zona Limpia activo.
rf_active_zl_model <- function(pointer, descriptor, descriptor_sha256) {
  rf_fields(pointer,
    c("contract_version", "model_id", "descriptor_key", "descriptor_sha256"),
    "Puntero de modelo ZL")
  if (!identical(pointer$contract_version, "rf_active_model_pointer_v1") ||
      !identical(pointer$model_id, "zl_problema")) {
    stop("Puntero de modelo ZL invalido")
  }
  rf_model_object_key(pointer$descriptor_key, "descriptor_key ZL")
  rf_sha256_text(pointer$descriptor_sha256, "descriptor_sha256 ZL")
  if (!identical(pointer$descriptor_sha256, descriptor_sha256)) {
    stop("Descriptor ZL no coincide con el puntero")
  }
  rf_model_contract(descriptor)
  rf_fields(descriptor, c("bundle_key", "bundle_sha256", "status",
    "activated_at"), "Modelo ZL activo")
  if (!identical(descriptor$model_id, "zl_problema") ||
      !identical(descriptor$adapter, "zl_xgboost") ||
      !identical(descriptor$target, "problema_zl") ||
      !identical(descriptor$unit, "cluster_dia") ||
      !identical(descriptor$preprocessing_id, "operativo_segmento") ||
      !identical(descriptor$status, "activo")) {
    stop("Descriptor no corresponde al modelo ZL activo")
  }
  rf_model_object_key(descriptor$bundle_key, "bundle_key ZL")
  rf_sha256_text(descriptor$bundle_sha256, "bundle_sha256 ZL")
  invisible(descriptor)
}

# Lee el bundle ZL activo y comprueba su identidad sin puntuar datos.
rf_read_active_zl_model <- function(store, cache) {
  pointer <- rf_store_json(store, "modelos/zona_limpia/current.json")
  descriptor_path <- rf_download_model_artifact(store, pointer$descriptor_key,
    pointer$descriptor_sha256, cache, ".json")
  descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
  descriptor <- jsonlite::read_json(descriptor_path, simplifyVector = TRUE)
  rf_active_zl_model(pointer, descriptor, descriptor_sha256)

  bundle_path <- rf_download_model_artifact(store, descriptor$bundle_key,
    descriptor$bundle_sha256, cache, ".rds")
  bundle <- readRDS(bundle_path)
  rf_initial_zl_bundle_contract(bundle)
  if (!identical(bundle$version_cluster, descriptor$cluster_version)) {
    stop("Bundle ZL incompatible con su descriptor activo")
  }
  list(pointer = pointer, descriptor = descriptor, bundle = bundle,
    bundle_path = bundle_path)
}

# Lee y valida el compuesto A0/P3 activo.
rf_read_active_aggregate_model <- function(store, cache) {
  pointer <- rf_store_json(store, "modelos/agregado/current.json")
  rf_fields(pointer,
    c("contract_version", "model_id", "descriptor_key", "descriptor_sha256"),
    "Puntero de modelo agregado")
  if (!identical(pointer$contract_version, "rf_active_model_pointer_v1") ||
      !identical(pointer$model_id, "com_agregado")) {
    stop("Puntero de modelo agregado invalido")
  }
  descriptor_path <- rf_download_model_artifact(store,
    pointer$descriptor_key, pointer$descriptor_sha256, cache, ".json")
  descriptor <- jsonlite::read_json(descriptor_path, simplifyVector = TRUE)
  rf_model_contract(descriptor)
  if (!identical(descriptor$model_id, "com_agregado") ||
      !identical(descriptor$adapter, "agregado_a0_p3") ||
      !identical(descriptor$target, "reclamos_com_total") ||
      !identical(descriptor$preprocessing_id, "P3_compacto") ||
      !identical(descriptor$status, "activo")) {
    stop("Descriptor no corresponde al modelo agregado activo")
  }
  bundle_path <- rf_download_model_artifact(store, descriptor$bundle_key,
    descriptor$bundle_sha256, cache, ".rds")
  bundle <- readRDS(bundle_path)
  rf_initial_aggregate_bundle_contract(bundle)
  if (!identical(bundle$version_cluster, descriptor$cluster_version)) {
    stop("Bundle agregado incompatible con su descriptor activo")
  }
  list(pointer = pointer, descriptor = descriptor, bundle = bundle,
    bundle_path = bundle_path)
}
