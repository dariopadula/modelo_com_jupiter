# Prueba el registro inmutable de la referencia espacial del pipeline.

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
source(file.path(root, "R/registro/registro_referencia_pipeline.R"))

temporary <- tempfile("referencia_pipeline_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
members_directory <- file.path(temporary, "version_cluster=v1")
dir.create(members_directory)
members_path <- file.path(members_directory, "members.parquet")
members <- data.table::data.table(
  cluster_id = c("a", "b"),
  punto_ref_id = c("p1", "p2"),
  x = c(1, 2),
  y = c(3, 4)
)
arrow::write_parquet(members, members_path)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)

result <- rf_register_initial_pipeline_reference(store, members_path,
  "fixture", file.path(temporary, "cache"))
active <- rf_read_pipeline_reference(store, file.path(temporary, "readback"))
duplicate <- try(rf_register_initial_pipeline_reference(store, members_path,
  "fixture", file.path(temporary, "duplicate")), silent = TRUE)

stopifnot(
  identical(result$status, "activada"),
  identical(result$cluster_version, "v1"),
  result$rows == 2L,
  nrow(active$members) == 2L,
  inherits(duplicate, "try-error")
)
cat("REGISTRO_REFERENCIA_PIPELINE_OK\n")
