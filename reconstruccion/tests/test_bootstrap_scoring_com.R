all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "",
  grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

stopifnot(rf_processed_equivalent(
  data.table::data.table(dia = structure(20734, class = "Date"), valor = 1L),
  data.table::data.table(dia = structure(20734L, class = "Date"), valor = 1)))
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))
source(file.path(root, "R/operacion/bootstrap_scoring_com.R"))

temporary <- tempfile("bootstrap_scoring_com_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
cache <- file.path(temporary, "cache")
staging <- file.path(temporary, "staging")
dir.create(staging)

# Derivados sinteticos: enero es necesario; febrero debe quedar fuera.
days <- as.Date("2026-01-01") + 0:2
features_january <- data.table::CJ(cluster_id = c("A", "B"), dia = days)
features_january[, `:=`(
  n_reclamos = as.integer(cluster_id == "A" & dia == days[[1L]]),
  tuvo_reclamo = cluster_id == "A" & dia == days[[1L]],
  n_contenedores_activos = 1L,
  version_cluster = "v1",
  columna_no_requerida = "fuera_del_bootstrap"
)]
features_february <- data.table::data.table(
  cluster_id = "C", dia = as.Date("2026-02-01"), n_reclamos = 0L,
  tuvo_reclamo = FALSE, n_contenedores_activos = 1L,
  version_cluster = "v1", columna_no_requerida = "futura"
)
records <- list(
  rf_processed_stage_partition(features_january, "features", "202601", staging),
  rf_processed_stage_partition(features_february, "features", "202602", staging)
)
checkpoint <- list(
  processed_through = as.Date("2026-02-01"),
  version_cluster = "v1",
  cutoff_policy = "01:00_America/Montevideo_y_COM_D-2",
  closure_status = "declarado"
)
checkpoint_record <- rf_processed_stage_checkpoint(checkpoint, staging)
for (record in records) rf_processed_put_record(store, record, cache)
rf_processed_put_record(store, checkpoint_record, cache)
rf_processed_activate(store, lapply(records, rf_processed_public_record),
  checkpoint_record, checkpoint, NULL, staging, cache)

# Entrega archivada y puntero crudo requeridos por el preflight.
raw_manifest <- list(
  contract_version = "crudos_store_v1", status = "ready",
  version_id = "crudos_v1", delivery_id = "entrega_v1",
  manifest_fingerprint = "fingerprint_crudos_v1"
)
raw_manifest_key <- "crudos/versions/crudos_v1/manifest.json"
invisible(rf_write_json(raw_manifest,
  file.path(store$root, raw_manifest_key)))
invisible(rf_write_json(list(
  contract_version = "crudos_pointer_v1", version_id = "crudos_v1",
  manifest_key = raw_manifest_key,
  manifest_fingerprint = raw_manifest$manifest_fingerprint
), file.path(store$root, "crudos/current.json")))
archive <- list(
  archive_contract_version = "crudos_v1", delivery_id = "entrega_v1",
  timezone = "America/Montevideo",
  coverage = list(
    list(family = "com", complete_through = "2026-01-01",
      available_through_timestamp = "2026-01-03T02:00:00-03:00"),
    list(family = "levante", complete_through = "2026-01-03",
      available_through_timestamp = "2026-01-03T02:00:00-03:00")
  )
)
invisible(rf_write_json(archive,
  file.path(store$root, "archivo/entrega_v1/manifest.json")))

# Modelo activo sintetico: se verifica, pero el bootstrap no puntua.
descriptor_key <- "modelos/com/versions/com_v1/descriptor.json"
bundle_key <- "modelos/com/versions/com_v1/bundle.rds"
bundle_path <- file.path(store$root, bundle_key)
dir.create(dirname(bundle_path), recursive = TRUE)
bundle <- list(
  version_cluster = "v1", rezago_reclamos_dias = 2L,
  features_modelo = "feature_a", prep = list(columnas = "feature_a"),
  coeficientes_prediccion = c(intercept = 0, feature_a = 1)
)
saveRDS(bundle, bundle_path)
descriptor <- list(
  contract_version = "rf_model_v1", model_id = "com_reclamo",
  model_version = "com_v1", adapter = "com_logistico",
  target = "reclamo_com", unit = "cluster_dia", cluster_version = "v1",
  features = "feature_a", preprocessing_id = "prep_v1",
  training_reference = "fixture_sintetico",
  availability = list(timezone = "America/Montevideo", com_lag_days = 2,
    levante_cutoff = "01:00:00"),
  bundle_key = bundle_key, bundle_sha256 = rf_model_file_sha256(bundle_path),
  status = "activo", activated_at = "2026-12-02T12:00:00-03:00"
)
descriptor_path <- file.path(store$root, descriptor_key)
invisible(rf_write_json(descriptor, descriptor_path))
invisible(rf_write_json(list(
  contract_version = "rf_active_model_pointer_v1", model_id = "com_reclamo",
  descriptor_key = descriptor_key,
  descriptor_sha256 = rf_model_file_sha256(descriptor_path)
), file.path(store$root, "modelos/com/current.json")))

result <- rf_bootstrap_com_scoring(store, cache, as.Date("2026-01-03"))
current <- rf_scoring_current(store)
snapshot <- rf_read_com_scoring_snapshot(store, current,
  file.path(temporary, "readback"))
stopifnot(
  identical(result$status, "activado"),
  result$state_day == as.Date("2026-01-03"),
  result$state_closed_through == as.Date("2026-01-01"),
  result$state_rows == 2L,
  setequal(snapshot$state$cluster_id, c("A", "B")),
  !"columna_no_requerida" %in% names(snapshot$state),
  !nrow(snapshot$predictions),
  !nrow(snapshot$controls)
)

# El mismo comando no puede reemplazar el primer estado ya activado.
stopifnot(inherits(try(rf_bootstrap_com_scoring(store, cache,
  as.Date("2026-01-03")), silent = TRUE), "try-error"))

cat("BOOTSTRAP_SCORING_COM_OK\n")
