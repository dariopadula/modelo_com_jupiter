# Registra el compuesto A0/P3 activo sin entrenar ni puntuar.

rf_initial_aggregate_bundle_contract <- function(bundle) {
  required <- c("a0", "p3", "scenario", "a0_trained_until",
    "version_cluster", "source_reference_id")
  if (!is.list(bundle) || length(setdiff(required, names(bundle)))) {
    stop("Bundle agregado inicial incompleto")
  }
  if (!identical(bundle$scenario, "P3_compacto") ||
      !inherits(bundle$a0, "gam") ||
      !inherits(bundle$p3, "xgb.Booster") ||
      length(bundle$a0_trained_until) != 1L ||
      is.na(as.Date(bundle$a0_trained_until))) {
    stop("Bundle agregado incompatible con A0/P3_compacto")
  }
  rf_text(bundle$version_cluster, "version_cluster del agregado")
  rf_text(bundle$source_reference_id, "source_reference_id del agregado")
  invisible(TRUE)
}

rf_aggregate_activation_timestamp <- function(now = Sys.time()) {
  value <- format(now, "%Y-%m-%dT%H:%M:%S%z", tz = "America/Montevideo")
  sub("([+-][0-9]{2})([0-9]{2})$", "\\1:\\2", value)
}

rf_register_initial_aggregate_model <- function(store, bundle_path,
    model_version, training_reference, cache,
    activated_at = rf_aggregate_activation_timestamp()) {
  if (rf_store_has(store, "modelos/agregado/current.json")) {
    stop("Registro inicial rechazado: ya existe un modelo agregado activo")
  }
  model_version <- rf_version_id(model_version)
  rf_text(training_reference, "training_reference agregado")
  rf_text(activated_at, "activated_at agregado")
  bundle_path <- normalizePath(bundle_path, winslash = "/", mustWork = TRUE)
  dir.create(cache, recursive = TRUE, showWarnings = FALSE)

  bundle <- readRDS(bundle_path)
  rf_initial_aggregate_bundle_contract(bundle)
  bundle_sha256 <- rf_model_file_sha256(bundle_path)
  bundle_key <- paste("modelos/agregado/objects",
    paste0(bundle_sha256, ".rds"), sep = "/")
  descriptor <- list(
    contract_version = "rf_model_v1",
    model_id = "com_agregado",
    model_version = model_version,
    adapter = "agregado_a0_p3",
    target = "reclamos_com_total",
    unit = "segmento_dia",
    cluster_version = bundle$version_cluster,
    features = c("media_tiempo_levante", "rms_q_7", "rms_w_7",
      "delta_q_7_60", "es_feriado"),
    preprocessing_id = "P3_compacto",
    training_reference = training_reference,
    availability = list(timezone = "America/Montevideo", com_lag_days = 2,
      levante_cutoff = "01:00:00"),
    bundle_key = bundle_key,
    bundle_sha256 = bundle_sha256,
    status = "activo",
    activated_at = activated_at
  )
  rf_model_contract(descriptor)

  staging <- tempfile("registro_modelo_agregado_", tmpdir = cache)
  dir.create(staging)
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  descriptor_path <- rf_write_json(descriptor,
    file.path(staging, "descriptor.json"))
  descriptor_sha256 <- rf_model_file_sha256(descriptor_path)
  descriptor_key <- paste("modelos/agregado/versions", model_version,
    "descriptor.json", sep = "/")

  if (!rf_store_has(store, bundle_key)) {
    rf_store_put(store, bundle_key, bundle_path)
  }
  if (!rf_store_has(store, descriptor_key)) {
    rf_store_put(store, descriptor_key, descriptor_path)
  }
  pointer <- list(contract_version = "rf_active_model_pointer_v1",
    model_id = "com_agregado", descriptor_key = descriptor_key,
    descriptor_sha256 = descriptor_sha256)
  pointer_path <- rf_write_json(pointer, file.path(staging, "current.json"))
  rf_store_put(store, "modelos/agregado/current.json", pointer_path)

  confirmed <- rf_read_active_aggregate_model(store,
    file.path(cache, "modelo_activo"))
  if (!identical(confirmed$descriptor$model_version, model_version)) {
    stop("No se confirmo el modelo agregado inicial")
  }
  invisible(list(status = "activado", model_version = model_version,
    cluster_version = descriptor$cluster_version,
    bundle_sha256 = bundle_sha256))
}
