# Prueba registro y lectura de referencias ZL sin datos reales.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R")); rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R")); rf_load_access(root)
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/registro/modelo_activo.R"))
source(file.path(root, "R/registro/registro_referencias_zl.R"))
temporary <- tempfile("referencias_zl_test_"); dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
segment <- data.frame(cluster_id = c("a", "b"), porc_nbi_segmento = 1:2,
  porc_asentamiento_nbi_segmento = 0, porc_vivienda_inadecuada_segmento = 0,
  densidad_pob_km2 = c(10, 20), cluster_multisegmento = FALSE,
  pct_posiciones_segmento_principal = 1)
segment_path <- file.path(temporary, "segment.parquet")
holidays_path <- file.path(temporary, "feriados.R")
arrow::write_parquet(segment, segment_path)
writeLines("diasDesc <- c('2026-01-01', '2026-12-25')", holidays_path)
store <- list(backend = "local", root = file.path(temporary, "store")); dir.create(store$root)
result <- rf_register_initial_zl_references(store, segment_path, holidays_path,
  "v1", "fixture", file.path(temporary, "cache"))
active <- rf_read_zl_references(store, file.path(temporary, "readback"))
stopifnot(identical(result$status, "activadas"), result$clusters == 2L,
  nrow(active$segment) == 2L, length(active$holidays) == 2L,
  identical(active$manifest$cluster_version, "v1"))
cat("REGISTRO_REFERENCIAS_ZL_OK\n")
