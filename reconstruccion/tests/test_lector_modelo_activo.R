all_arguments <- commandArgs(trailingOnly = FALSE)
test_path <- sub("^--file=", "", grep("^--file=", all_arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(test_path), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/almacen.R"))
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))

temporary <- tempfile("modelo_activo_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
cache <- file.path(temporary, "cache")

descriptor_key <- "modelos/com/versions/com_d2_v1/descriptor.json"
bundle_key <- "modelos/com/versions/com_d2_v1/bundle.rds"
descriptor_path <- file.path(store$root, descriptor_key)
bundle_path <- file.path(store$root, bundle_key)
dir.create(dirname(descriptor_path), recursive = TRUE)

bundle <- list(
  version_cluster = "v2026_05_25",
  rezago_reclamos_dias = 2L,
  features_modelo = c("feature_a", "feature_b"),
  prep = list(columnas = c("feature_a", "feature_b")),
  coeficientes_prediccion = c(intercept = 0, feature_a = 1, feature_b = -1)
)
saveRDS(bundle, bundle_path)
bundle_hash <- rf_model_file_sha256(bundle_path)
descriptor <- list(
  contract_version = "rf_model_v1",
  model_id = "com_reclamo",
  model_version = "com_d2_v1",
  adapter = "com_logistico",
  target = "reclamo_com",
  unit = "cluster_dia",
  cluster_version = "v2026_05_25",
  features = c("feature_a", "feature_b"),
  preprocessing_id = "logistico_reducido_d2",
  training_reference = "fixture_sintetico",
  availability = list(timezone = "America/Montevideo", com_lag_days = 2,
    levante_cutoff = "01:00:00"),
  bundle_key = bundle_key,
  bundle_sha256 = bundle_hash,
  status = "activo",
  activated_at = "2026-12-02T12:00:00-03:00"
)
invisible(rf_write_json(descriptor, descriptor_path))
descriptor_hash <- rf_model_file_sha256(descriptor_path)
pointer <- list(
  contract_version = "rf_active_model_pointer_v1",
  model_id = "com_reclamo",
  descriptor_key = descriptor_key,
  descriptor_sha256 = descriptor_hash
)
invisible(rf_write_json(pointer, file.path(store$root, "modelos/com/current.json")))

active <- rf_read_active_com_model(store, cache)
stopifnot(
  identical(active$bundle$model_id, "com_reclamo"),
  identical(active$bundle$model_version, "com_d2_v1"),
  identical(active$bundle$version_cluster, descriptor$cluster_version),
  file.exists(active$bundle_path)
)

# La cache verificada es idempotente.
again <- rf_read_active_com_model(store, cache)
stopifnot(identical(active$bundle, again$bundle))

# Una cache dañada se reemplaza desde el objeto canonico verificado.
writeLines("cache_invalida", active$bundle_path)
recovered <- rf_read_active_com_model(store, cache)
stopifnot(identical(active$bundle, recovered$bundle))

# Una alteracion del bundle canonico falla al usar una cache nueva.
saveRDS(list(alterado = TRUE), bundle_path)
stopifnot(inherits(try(rf_read_active_com_model(store,
  file.path(temporary, "cache_alterada")), silent = TRUE), "try-error"))

cat("LECTOR_MODELO_COM_ACTIVO_OK\n")
