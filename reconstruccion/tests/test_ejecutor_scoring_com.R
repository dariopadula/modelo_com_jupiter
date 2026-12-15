all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "",
  grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "R/modelos/com_logistico.R"))
source(file.path(root, "R/operacion/contrato_scoring_com.R"))
source(file.path(root, "R/operacion/estado_com.R"))
source(file.path(root, "R/operacion/estado_scoring_com.R"))
source(file.path(root, "R/operacion/preflight_scoring_com.R"))
source(file.path(root, "R/operacion/bootstrap_scoring_com.R"))
source(file.path(root, "R/operacion/scoring_incremental_com.R"))
source(file.path(root, "R/operacion/ejecutor_scoring_com.R"))

temporary <- tempfile("ejecutor_scoring_com_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
cache <- file.path(temporary, "cache")
staging <- file.path(temporary, "staging")
dir.create(staging)
write_store_json <- function(value, key) {
  invisible(rf_write_json(value, file.path(store$root, key)))
}

# Dos clusters y cinco dias puntuables; febrero comprueba el filtro de particion.
days <- as.Date("2026-01-01") + 0:4
features_january <- data.table::CJ(cluster_id = c("A", "B"), dia = days)
features_january[, `:=`(
  n_reclamos = as.integer(cluster_id == "A" & dia == days[[1L]]),
  tuvo_reclamo = cluster_id == "A" & dia == days[[1L]],
  n_contenedores_activos = 1L,
  version_cluster = "v1",
  dias_historia_observada_cluster = as.integer(dia - min(days)),
  columna_no_requerida = "no_leer"
)]
features_february <- data.table::data.table(
  cluster_id = "C", dia = as.Date("2026-02-01"), n_reclamos = 0L,
  tuvo_reclamo = FALSE, n_contenedores_activos = 1L,
  version_cluster = "v1", dias_historia_observada_cluster = 31L,
  columna_no_requerida = "futura"
)

# El avance compacto del estado debe coincidir con reconstruir el mismo corte
# desde la historia completa.
initial_state_check <- rf_build_com_state(
  features_january[dia <= days[[3L]]], days[[3L]], days[[1L]])
incremental_state_check <- rf_update_com_state(initial_state_check,
  features_january[dia >= days[[2L]]], days[[5L]], days[[3L]])
full_state_check <- rf_build_com_state(features_january,
  days[[5L]], days[[3L]])
stopifnot(isTRUE(all.equal(incremental_state_check, full_state_check,
  check.attributes = FALSE, tolerance = 0)))

# Un cluster historico sin filas en el bloque reciente se conserva inactivo y
# no debe impedir el avance del resto del universo.
retired <- data.table::copy(initial_state_check[1L])
retired[, cluster_id := "Z"]
state_with_retired <- data.table::rbindlist(list(initial_state_check, retired))
retired_update <- rf_update_com_state(state_with_retired,
  features_january[dia >= days[[2L]]], days[[5L]], days[[3L]])
stopifnot(
  "Z" %in% retired_update$cluster_id,
  identical(retired_update[cluster_id == "Z"]$cluster_activo_fecha_estado,
    FALSE)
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

# Puntero crudo y cobertura archivada: COM alcanza exactamente D-2 para enero 5.
raw_manifest <- list(
  contract_version = "crudos_store_v1", status = "ready",
  version_id = "crudos_v1", delivery_id = "entrega_v1",
  manifest_fingerprint = "fingerprint_crudos_v1"
)
raw_manifest_key <- "crudos/versions/crudos_v1/manifest.json"
write_store_json(raw_manifest, raw_manifest_key)
write_store_json(list(
  contract_version = "crudos_pointer_v1", version_id = "crudos_v1",
  manifest_key = raw_manifest_key,
  manifest_fingerprint = raw_manifest$manifest_fingerprint
), "crudos/current.json")
write_store_json(list(
  archive_contract_version = "crudos_v1", delivery_id = "entrega_v1",
  timezone = "America/Montevideo",
  coverage = list(
    list(family = "com", complete_through = "2026-01-03",
      available_through_timestamp = "2026-01-05T02:00:00-03:00"),
    list(family = "levante", complete_through = "2026-01-05",
      available_through_timestamp = "2026-01-05T02:00:00-03:00")
  )
), "archivo/entrega_v1/manifest.json")

# Bundle minimo que puntua una columna operativa ya presente en features.
descriptor_key <- "modelos/com/versions/com_v1/descriptor.json"
bundle_key <- "modelos/com/versions/com_v1/bundle.rds"
bundle_path <- file.path(store$root, bundle_key)
dir.create(dirname(bundle_path), recursive = TRUE)
bundle <- list(
  version_cluster = "v1", rezago_reclamos_dias = 2L,
  features_modelo = "n_contenedores_activos",
  prep = list(n_contenedores_activos = list(
    mediana = 1, media = 0, desvio = 1, agregar_na = FALSE
  )),
  coeficientes_prediccion = c(intercept = 0,
    n_contenedores_activos = 0.1)
)

# Puntuar una fila con features historicas ya preparadas conserva el resultado
# del adaptador que recalcula la historia completa.
derived_feature <- "dias_desde_ultimo_reclamo_o_inicio_trunc_90"
derived_model <- bundle
derived_model$features_modelo <- derived_feature
derived_model$prep <- stats::setNames(list(list(
  mediana = 0, media = 0, desvio = 1, agregar_na = FALSE
)), derived_feature)
derived_model$coeficientes_prediccion <- c(intercept = 0, derived = 0.1)
names(derived_model$coeficientes_prediccion)[[2L]] <- derived_feature
prepared_history <- aplicar_rezago_historia_reclamos(
  data.table::copy(features_january), 2L)
score_full <- rf_score_com(features_january, derived_model, days[[5L]], 2L)
score_prepared <- rf_score_com(
  prepared_history[dia == data.table::as.IDate(days[[5L]])],
  derived_model, days[[5L]], 2L, precomputed = TRUE)
stopifnot(isTRUE(all.equal(score_full$pred_prob, score_prepared$pred_prob,
  tolerance = 0)))

retired_marks <- list(
  levante_available_through = as.POSIXct(paste(days[[5L]], "02:00:00"),
    tz = "America/Montevideo"),
  com_complete_through = days[[3L]],
  timezone = "America/Montevideo",
  cutoff_policy = "01:00_America/Montevideo_y_COM_D-2"
)
retired_run <- rf_run_com_incremental(
  features_january[dia >= days[[2L]]], bundle, state_with_retired,
  marks = retired_marks, through_day = days[[5L]])
stopifnot("Z" %in% retired_run$state$cluster_id)
saveRDS(bundle, bundle_path)
descriptor <- list(
  contract_version = "rf_model_v1", model_id = "com_reclamo",
  model_version = "com_v1", adapter = "com_logistico",
  target = "reclamo_com", unit = "cluster_dia", cluster_version = "v1",
  features = "n_contenedores_activos", preprocessing_id = "prep_v1",
  training_reference = "fixture_sintetico",
  availability = list(timezone = "America/Montevideo", com_lag_days = 2,
    levante_cutoff = "01:00:00"),
  bundle_key = bundle_key, bundle_sha256 = rf_model_file_sha256(bundle_path),
  status = "activo", activated_at = "2026-12-02T12:00:00-03:00"
)
descriptor_path <- file.path(store$root, descriptor_key)
write_store_json(descriptor, descriptor_key)
write_store_json(list(
  contract_version = "rf_active_model_pointer_v1", model_id = "com_reclamo",
  descriptor_key = descriptor_key,
  descriptor_sha256 = rf_model_file_sha256(descriptor_path)
), "modelos/com/current.json")

bootstrap <- rf_bootstrap_com_scoring(store, cache, as.Date("2026-01-03"))
first <- rf_run_active_com_scoring(store, cache, as.Date("2026-01-04"))
first_snapshot <- rf_read_com_scoring_snapshot(store, NULL,
  file.path(temporary, "read_first"))
stopifnot(
  identical(bootstrap$status, "activado"),
  identical(first$status, "activado"),
  first$state_day == as.Date("2026-01-04"),
  first$state_closed_through == as.Date("2026-01-02"),
  nrow(first_snapshot$predictions) == 2L,
  nrow(first_snapshot$controls) == 1L
)

second <- rf_run_active_com_scoring(store, cache, as.Date("2026-01-05"))
second_current <- rf_scoring_current(store)
second_snapshot <- rf_read_com_scoring_snapshot(store, second_current,
  file.path(temporary, "read_second"))
stopifnot(
  identical(second$status, "activado"),
  identical(second$previous_version_id, first$version_id),
  second$state_day == as.Date("2026-01-05"),
  second$state_closed_through == as.Date("2026-01-03"),
  nrow(second_snapshot$predictions) == 4L,
  nrow(second_snapshot$controls) == 2L,
  all(second_snapshot$predictions$version_modelo == "com_v1"),
  setequal(second_snapshot$state$cluster_id, c("A", "B")),
  !anyDuplicated(second_snapshot$controls$dia_objetivo)
)

# El lector acota columnas y no incorpora la particion futura.
processed <- rf_processed_current(store)
active <- rf_read_active_com_model(store, file.path(cache, "modelo_lector"))
loaded <- rf_read_com_incremental_features(store, processed,
  as.Date("2026-01-05"), active$bundle, file.path(cache, "lector"))
stopifnot(
  identical(names(loaded), rf_com_incremental_feature_columns(active$bundle)),
  setequal(loaded$cluster_id, c("A", "B")),
  !"columna_no_requerida" %in% names(loaded)
)

# Una repeticion sin novedades conserva el puntero actual.
repeated <- rf_run_active_com_scoring(store, cache, as.Date("2026-01-05"))
stopifnot(
  identical(repeated$status, "sin_cambios"),
  identical(repeated$version_id, second$version_id),
  identical(rf_scoring_current(store)$manifest$version_id, second$version_id)
)

# Un reintento reemplaza el control previo del mismo dia.
prior_control <- data.table::data.table(
  dia_objetivo = as.Date("2026-01-06"),
  estado_prediccion = "no_generada", motivo = "com_no_cerrado_para_features"
)
new_control <- data.table::data.table(
  dia_objetivo = as.Date("2026-01-06"),
  estado_prediccion = "generada", motivo = "procesado"
)
merged_control <- rf_merge_com_scoring_controls(prior_control, new_control)
stopifnot(
  nrow(merged_control) == 1L,
  identical(merged_control$estado_prediccion, "generada")
)

cat("EJECUTOR_SCORING_COM_OK\n")
