# Prueba el registro y la lectura del compuesto A0/P3 con un fixture pequeno.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_modelo_agregado.R"))

temporary <- tempfile("registro_agregado_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)

a0 <- structure(list(fixture = TRUE), class = c("gam", "glm", "lm"))
p3 <- structure(list(fixture = TRUE), class = "xgb.Booster")
bundle <- list(a0 = a0, p3 = p3, scenario = "P3_compacto",
  a0_trained_until = as.Date("2025-12-31"), version_cluster = "v1",
  source_reference_id = "fixture")
bundle_path <- file.path(temporary, "bundle.rds")
saveRDS(bundle, bundle_path)

result <- rf_register_initial_aggregate_model(store, bundle_path,
  "a0_p3_compacto_r07", "fixture", file.path(temporary, "cache"),
  activated_at = "2026-12-04T12:00:00-03:00")
active <- rf_read_active_aggregate_model(store,
  file.path(temporary, "readback"))

stopifnot(
  identical(result$status, "activado"),
  identical(active$descriptor$model_version, "a0_p3_compacto_r07"),
  identical(active$descriptor$cluster_version, "v1"),
  identical(active$bundle$scenario, "P3_compacto")
)
stopifnot(inherits(try(rf_register_initial_aggregate_model(store, bundle_path,
  "a0_p3_compacto_r07", "fixture", file.path(temporary, "cache")),
  silent = TRUE), "try-error"))

cat("REGISTRO_MODELO_AGREGADO_OK\n")
