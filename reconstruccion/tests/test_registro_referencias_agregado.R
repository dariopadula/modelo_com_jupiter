# Prueba el registro de geografia y feriados A0/P3 con fixtures pequenos.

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
source(file.path(root, "R/registro/registro_referencias_zl.R"))
source(file.path(root, "R/registro/registro_referencias_agregado.R"))

temporary <- tempfile("referencias_agregado_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
admin_path <- file.path(temporary, "admin.parquet")
segment_path <- file.path(temporary, "segment.parquet")
holidays_path <- file.path(temporary, "feriados.R")
arrow::write_parquet(data.frame(cluster_id = c("a", "b"),
  nombre_barrio_ine = c("A", "B")), admin_path)
arrow::write_parquet(data.frame(cluster_id = c("a", "b"),
  segmento = c("1", "2")), segment_path)
writeLines("diasDesc <- c('2026-01-01', '2026-12-25')", holidays_path)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)

result <- rf_register_initial_aggregate_references(store, admin_path,
  segment_path, holidays_path, "v1", "fixture",
  file.path(temporary, "cache"))
active <- rf_read_aggregate_references(store,
  file.path(temporary, "readback"))

stopifnot(result$clusters == 2L, result$holidays == 2L,
  nrow(active$geography) == 2L,
  identical(active$manifest$cluster_version, "v1"),
  identical(names(active$geography),
    c("version_cluster", "cluster_id", "barrio", "segmento")))
cat("REGISTRO_REFERENCIAS_AGREGADO_OK\n")
