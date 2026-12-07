# Prueba configuracion, identidad e idempotencia liviana del orquestador.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)
source(file.path(root, "R/operacion/pipeline_operativo.R"))

temporary <- tempfile("pipeline_operativo_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
relative <- paste0("runtime/", basename(temporary))
local_config <- rf_config(root, env = c(
  INGESTA_LOCAL_ROOT = paste0(relative, "/ingesta"),
  PIPELINE_LOCAL_ROOT = paste0(relative, "/procesado"),
  APP_LOCAL_ROOT = paste0(relative, "/app")
))
stores <- rf_pipeline_stores(local_config)
stopifnot(
  identical(rf_pipeline_manifest_key(local_config), "manifest.json"),
  stores$input$backend == "local",
  stores$processed$backend == "local",
  stores$publication$backend == "local"
)

remote_config <- rf_config(root, env = c(
  INGESTA_INPUT_BACKEND = "cloudera_s3",
  PIPELINE_STORAGE_BACKEND = "cloudera_s3",
  APP_DATA_SOURCE = "cloudera_s3",
  PIPELINE_S3_BUCKET = "fixture",
  INGESTA_S3_PREFIX = "ingesta",
  INGESTA_S3_MANIFEST_KEY = "ingesta/manifest.json",
  PIPELINE_PROCESADO_S3_PREFIX = "procesado",
  PIPELINE_S3_PREFIX = "publicacion",
  APP_S3_BUCKET = "fixture",
  APP_S3_PREFIX = "publicacion"
))
stopifnot(identical(rf_pipeline_manifest_key(remote_config), "manifest.json"))

plan <- list(
  processed_version_id = "procesado_v1",
  com = list(manifest = list(version_id = "com_v1")),
  zl = list(manifest = list(version_id = "zl_v1")),
  aggregate = list(manifest = list(version_id = "agregado_v1")),
  references = list(manifest = list(reference_version = "app_ref_v1"))
)
provenance <- rf_pipeline_provenance(plan)
first_id <- rf_pipeline_publication_id(as.Date("2026-10-08"), provenance)
second_id <- rf_pipeline_publication_id(as.Date("2026-10-08"), provenance)
stopifnot(
  identical(first_id, second_id),
  grepl("^app_20261008_[0-9a-f]{12}$", first_id),
  !rf_pipeline_publication_matches(stores$publication,
    file.path(temporary, "publication_cache"), provenance)
)

cat("PIPELINE_OPERATIVO_LIVIANO_OK\n")
