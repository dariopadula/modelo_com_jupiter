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
