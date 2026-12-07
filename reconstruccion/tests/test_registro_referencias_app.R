# Prueba registro y lectura del maestro/mapa de la app.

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
source(file.path(root, "R/registro/registro_referencias_app.R"))

temporary <- tempfile("referencias_app_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
master <- data.frame(version_cluster = "v1", cluster_id = c("a", "b"),
  barrio = c("A", "B"), cod_barrio_ine = c("1", "2"), x = 1:2, y = 3:4)
package_path <- file.path(temporary, "entrada.rds")
shape_path <- file.path(temporary, "barrios.gpkg")
saveRDS(list(master = master), package_path)
writeBin(as.raw(1:10), shape_path)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)

result <- rf_register_initial_app_references(store, package_path, shape_path,
  "fixture", file.path(temporary, "cache"))
active <- rf_read_app_references(store, file.path(temporary, "readback"))
stopifnot(result$clusters == 2L, nrow(active$master) == 2L,
  identical(active$manifest$cluster_version, "v1"),
  file.exists(active$shape_path))
cat("REGISTRO_REFERENCIAS_APP_OK\n")
