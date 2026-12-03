# Registra el primer bundle COM activo en el almacen versionado.
# Escribe bundle y descriptor inmutables; activa el puntero solamente al final.

rf_activation_timestamp <- function(now = Sys.time()) {
  value <- format(now, "%Y-%m-%dT%H:%M:%S%z",
    tz = "America/Montevideo")
  sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", value)
}

rf_initial_com_bundle_contract <- function(bundle) {
  required <- c("version_cluster", "rezago_reclamos_dias",
    "features_modelo", "prep", "coeficientes_prediccion")
  if (!is.list(bundle) || length(setdiff(required, names(bundle)))) {
    stop("Bundle COM inicial incompleto")
  }
  rf_text(bundle$version_cluster, "version_cluster del bundle")
  features <- as.character(bundle$features_modelo)
  if (!length(features) || anyNA(features) || any(!nzchar(features)) ||
      anyDuplicated(features) ||
      !identical(as.integer(bundle$rezago_reclamos_dias), 2L) ||
      !is.list(bundle$prep) || length(setdiff(features, names(bundle$prep))) ||
      !is.numeric(bundle$coeficientes_prediccion) ||
      !length(bundle$coeficientes_prediccion) ||
      any(!is.finite(bundle$coeficientes_prediccion))) {
    stop("Bundle COM inicial incompatible con el adaptador D-2")
  }
  invisible(TRUE)
}

rf_register_initial_com_model <- function(store, bundle_path, model_version,
    training_reference, cache, activated_at = rf_activation_timestamp()) {
  if (rf_store_has(store, "modelos/com/current.json")) {
    stop("Registro inicial rechazado: ya existe un modelo COM activo")
  }
  model_version <- rf_version_id(model_version)
  rf_text(training_reference, "training_reference")
  rf_text(activated_at, "activated_at")
  bundle_path <- normalizePath(bundle_path, winslash = "/", mustWork = TRUE)
  if (dir.exists(bundle_path)) stop("El bundle COM debe ser un archivo RDS")
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)

  bundle <- readRDS(bundle_path)
  rf_initial_com_bundle_contract(bundle)
  bundle_sha256 <- rf_model_file_sha256(bundle_path)
  bundle_key <- paste("modelos", "com", "objects",
    paste0(bundle_sha256, ".rds"), sep = "/")

  descriptor <- list(
    contract_version = "rf_model_v1",
    model_id = "com_reclamo",
    model_version = model_version,
    adapter = "com_logistico",
    target = "reclamo_com",
    unit = "cluster_dia",
    cluster_version = bundle$version_cluster,
    features = as.character(bundle$features_modelo),
    preprocessing_id = "logistico_reducido_d2",
    training_reference = training_reference,
    availability = list(
      timezone = "America/Montevideo",
      com_lag_days = 2,
      levante_cutoff = "01:00:00"
    ),
    bundle_key = bundle_key,
    bundle_sha256 = bundle_sha256,
    status = "activo",
    activated_at = activated_at
  )
  rf_model_contract(descriptor)

  staging <- tempfile("registro_modelo_com_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  descriptor_path <- rf_write_json(descriptor,
    file.path(staging, "descriptor.json"))
  descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
  descriptor_key <- paste("modelos", "com", "versions", model_version,
    "descriptor.json", sep = "/")

  if (!rf_store_has(store, bundle_key)) {
    rf_store_put(store, bundle_key, bundle_path)
  }
  rf_download_model_artifact(store, bundle_key, bundle_sha256,
    file.path(cache, "verificacion"), ".rds")
  if (!rf_store_has(store, descriptor_key)) {
    rf_store_put(store, descriptor_key, descriptor_path)
  }
  rf_download_model_artifact(store, descriptor_key, descriptor_sha256,
    file.path(cache, "verificacion"), ".json")

  pointer <- list(
    contract_version = "rf_active_model_pointer_v1",
    model_id = "com_reclamo",
    descriptor_key = descriptor_key,
    descriptor_sha256 = descriptor_sha256
  )
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "modelos/com/current.json", pointer_path)

  confirmed <- rf_read_active_com_model(store,
    file.path(cache, "modelo_activo"))
  if (!identical(confirmed$descriptor$model_version, model_version) ||
      !identical(confirmed$descriptor$bundle_sha256, bundle_sha256)) {
    stop("No se confirmo el modelo COM inicial")
  }
  invisible(list(
    status = "activado",
    model_version = model_version,
    cluster_version = descriptor$cluster_version,
    bundle_sha256 = bundle_sha256,
    descriptor_sha256 = descriptor_sha256
  ))
}
