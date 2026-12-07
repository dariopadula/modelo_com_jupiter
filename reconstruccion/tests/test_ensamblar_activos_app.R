# Prueba adaptadores COM/ZL/agregado antes de escribir productos.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/publicacion/productos_app.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))

day <- as.Date("2026-10-08")
common <- data.table::data.table(cluster_id = c("a", "b"),
  dia_objetivo = day, version_cluster = "v1", pred_prob = c(0.8, 0.2),
  ranking_dia = 1:2, percentil_riesgo = c(0.5, 1),
  timestamp_ejecucion = as.POSIXct("2026-10-08 12:00:00", tz = "America/Montevideo"),
  estado_prediccion = "generada", target_app = "fixture")
com <- data.table::copy(common)
com[, `:=`(modelo_id = "com_reclamo", version_modelo = "com_v1",
  n_contenedores_activos = 1L, tuvo_reclamo_observado = NA_integer_,
  n_reclamos_observado = NA_integer_, estado_observacion = "pendiente")]
zl <- data.table::copy(common)
zl[, `:=`(modelo_id = "zl_problema", version_modelo = "zl_v1",
  hay_zl_visita_efectiva = NA_integer_, problema_zl_observado = NA_integer_,
  n_zl_problema_comparable = NA_integer_, estado_observacion_zl = "pendiente")]
scores <- rf_prepare_app_scores(com, zl, as.Date("2026-10-06"))
master <- data.table::data.table(version_cluster = "v1",
  cluster_id = c("a", "b"), barrio = c("A", "B"),
  cod_barrio_ine = c("1", "2"), x = 1:2, y = 3:4)
rf_validate_app_day(scores, master)

barrio <- data.table::data.table(escenario = "P3_compacto",
  split_modelo = "fuera_split", barrio = c("A", "B"), dia_objetivo = day,
  observado = NA_integer_, predicho = c(0.4, 0.6), n_clusters = 1L)
city <- data.table::data.table(escenario = "P3_compacto",
  split_modelo = "fuera_split", dia_objetivo = day, observado = NA_integer_,
  predicho = 1, n_clusters = 2L)
series <- rf_prepare_app_series(barrio, city)
stopifnot(nrow(scores) == 4L, nrow(series) == 3L,
  sum(series[nivel_territorial == "barrio"]$clusters_estimados) ==
    series[nivel_territorial == "montevideo"]$clusters_estimados,
  all(series$estado_observacion == "pendiente_validacion"))

temporary <- tempfile("ensamblar_app_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
scores_path <- file.path(temporary, "scores")
shape_path <- file.path(temporary, "barrios.gpkg")
writeBin(as.raw(1:10), shape_path)
arrow::write_dataset(scores, scores_path, format = "parquet",
  partitioning = c("dia_objetivo", "modelo_id"))
manifest <- rf_build_app_products(list(scores_path = scores_path,
  series = series, master = master, shape_path = shape_path,
  days_validation = as.character(day), provenance = list(fixture = TRUE),
  label = "fixture"), file.path(temporary, "publicacion"))
stopifnot(identical(manifest$status, "ready"),
  identical(manifest$operational_day, "2026-10-08"),
  manifest$detail_rows == 4L)
cat("ENSAMBLAR_ACTIVOS_APP_OK\n")
