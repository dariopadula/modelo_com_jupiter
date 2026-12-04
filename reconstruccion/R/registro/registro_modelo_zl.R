# Registra el primer bundle ZL activo; no entrena ni puntua datos.

rf_initial_zl_bundle_contract <- function(bundle) {
  required <- c("model_id", "model_version", "version_cluster", "scenario",
    "feature_set_zl", "features_numericas", "features_categoricas",
    "random_dia_estratificado_mes")
  if (!is.list(bundle) || length(setdiff(required, names(bundle)))) {
    stop("Bundle ZL inicial incompleto")
  }
  features <- as.character(bundle$features_numericas)
  scenario <- bundle$random_dia_estratificado_mes
  if (!identical(bundle$model_id, "zl_problema") ||
      !identical(bundle$feature_set_zl, "operativo_segmento") ||
      !identical(bundle$scenario, "random_dia_estratificado_mes") ||
      !length(features) || anyNA(features) || any(!nzchar(features)) ||
      anyDuplicated(features) || length(bundle$features_categoricas) ||
      !is.list(scenario) || !all(c("fit", "prep") %in% names(scenario)) ||
      is.null(scenario$fit) || !is.list(scenario$prep) ||
      !all(features %in% names(scenario$prep$medianas))) {
    stop("Bundle ZL incompatible con operativo_segmento")
  }
  rf_text(bundle$version_cluster, "version_cluster del bundle ZL")
  rf_text(bundle$model_version, "model_version del bundle ZL")
  invisible(TRUE)
}

rf_zl_activation_timestamp <- function(now = Sys.time()) {
  value <- format(now, "%Y-%m-%dT%H:%M:%S%z",
    tz = "America/Montevideo")
  sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", value)
}

rf_register_initial_zl_model <- function(store, bundle_path, model_version,
    training_reference, cache, activated_at = rf_zl_activation_timestamp()) {
  if (rf_store_has(store, "modelos/zona_limpia/current.json")) {
    stop("Registro inicial rechazado: ya existe un modelo ZL activo")
  }
  model_version <- rf_version_id(model_version)
  rf_text(training_reference, "training_reference ZL")
  rf_text(activated_at, "activated_at ZL")
  bundle_path <- normalizePath(bundle_path, winslash = "/", mustWork = TRUE)
  if (dir.exists(bundle_path)) stop("El bundle ZL debe ser un archivo RDS")
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)

  bundle <- readRDS(bundle_path)
  rf_initial_zl_bundle_contract(bundle)
  bundle_sha256 <- rf_model_file_sha256(bundle_path)
  bundle_key <- paste("modelos", "zona_limpia", "objects",
    paste0(bundle_sha256, ".rds"), sep = "/")
  descriptor <- list(
    contract_version = "rf_model_v1",
    model_id = "zl_problema",
    model_version = model_version,
    adapter = "zl_xgboost",
    target = "problema_zl",
    unit = "cluster_dia",
    cluster_version = bundle$version_cluster,
    features = as.character(bundle$features_numericas),
    preprocessing_id = "operativo_segmento",
    training_reference = training_reference,
    availability = list(timezone = "America/Montevideo",
      com_lag_days = 2, levante_cutoff = "01:00:00"),
    bundle_key = bundle_key,
    bundle_sha256 = bundle_sha256,
    status = "activo",
    activated_at = activated_at
  )
  rf_model_contract(descriptor)

  staging <- tempfile("registro_modelo_zl_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  descriptor_path <- rf_write_json(descriptor,
    file.path(staging, "descriptor.json"))
  descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
  descriptor_key <- paste("modelos", "zona_limpia", "versions",
    model_version, "descriptor.json", sep = "/")

  if (!rf_store_has(store, bundle_key)) rf_store_put(store, bundle_key,
    bundle_path)
  rf_download_model_artifact(store, bundle_key, bundle_sha256,
    file.path(cache, "verificacion"), ".rds")
  if (!rf_store_has(store, descriptor_key)) rf_store_put(store,
    descriptor_key, descriptor_path)
  rf_download_model_artifact(store, descriptor_key, descriptor_sha256,
    file.path(cache, "verificacion"), ".json")

  pointer <- list(contract_version = "rf_active_model_pointer_v1",
    model_id = "zl_problema", descriptor_key = descriptor_key,
    descriptor_sha256 = descriptor_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "modelos/zona_limpia/current.json", pointer_path)
  confirmed <- rf_read_active_zl_model(store,
    file.path(cache, "modelo_activo"))
  if (!identical(confirmed$descriptor$model_version, model_version) ||
      !identical(confirmed$descriptor$bundle_sha256, bundle_sha256)) {
    stop("No se confirmo el modelo ZL inicial")
  }
  invisible(list(status = "activado", model_version = model_version,
    cluster_version = descriptor$cluster_version,
    bundle_sha256 = bundle_sha256,
    descriptor_sha256 = descriptor_sha256))
}
