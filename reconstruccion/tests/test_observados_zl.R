# Prueba preparacion y resumen de observados ZL sin ejecutar asignacion espacial.

all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/",
  mustWork = TRUE)

source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
library(data.table)
source(file.path(root, "R/ingesta/preparar_datos_com.R"))
source(file.path(root, "R/features/zl_observados.R"))
source(file.path(root, "R/publicacion/ensamblar_activos_app.R"))
source(file.path(root, "R/acceso/almacen.R"))
source(file.path(root, "R/acceso/derivados_versionados.R"))
source(file.path(root, "R/acceso/observados_zl_versionados.R"))
source(file.path(root, "R/registro/contratos.R"))
source(file.path(root, "R/publicacion/historico_bloques.R"))
source(file.path(root, "R/publicacion/versiones.R"))
source(file.path(root, "R/publicacion/actualizar_observados_app.R"))

raw <- data.table::data.table(
  id = c("limpio", "problema", "sin_visita", "repetido"),
  fecha_de_reclamo = rep("2026-10-05 12:00:00", 4L),
  fecha_resuelto = rep("2026-10-05 13:00:00", 4L),
  incidente = c(
    "Zona limpia - Limpio - No intervenido",
    "Zona limpia - Contenedor desbordado",
    "Zona limpia - No visitado",
    "Zona limpia - Basura fuera"
  ),
  repetido = c(NA, NA, NA, "true"),
  latitud = NA_real_, longitud = NA_real_
)
events <- rf_prepare_zl_observation_events(raw)
stopifnot(
  nrow(events) == 3L,
  sum(events$es_zl_visita_efectiva) == 2L,
  sum(events$es_zl_problema_comparable) == 1L
)

omitted <- data.table::copy(raw[1L])
omitted[, incidente := "Zona limpia - Omitido"]
omitted_event <- rf_prepare_zl_observation_events(omitted)
stopifnot(
  nrow(omitted_event) == 1L,
  identical(omitted_event$tipo_zl, "no_visitado"),
  !omitted_event$es_zl_visita_efectiva
)

assignments <- events[, .(
  id, dia,
  cluster_id = c("a", "a", "b"),
  estado_asignacion_com = "asignado"
)]
observations <- rf_summarize_zl_observations(
  assignments, events, "v1", c("a", "b")
)
stopifnot(
  nrow(observations) == 1L,
  identical(observations$cluster_id, "a"),
  observations$n_zl_visitas_efectivas == 2L,
  observations$n_zl_problema_comparable == 1L,
  observations$hay_zl_visita_efectiva,
  observations$hay_zl_problema_comparable
)

unmapped <- data.table::copy(raw[1L])
unmapped[, incidente := "Zona limpia - Etiqueta futura"]
error <- try(rf_prepare_zl_observation_events(unmapped), silent = TRUE)
stopifnot(inherits(error, "try-error"))

scores <- data.table::CJ(
  cluster_id = c("a", "b"),
  dia_objetivo = as.Date(c("2026-10-05", "2026-10-07"))
)
observed_scores <- rf_apply_zl_observations(
  scores, observations, as.Date("2026-10-06")
)
stopifnot(
  observed_scores[cluster_id == "a" & dia_objetivo == as.Date("2026-10-05"),
    hay_zl_visita_efectiva] == 1L,
  observed_scores[cluster_id == "a" & dia_objetivo == as.Date("2026-10-05"),
    problema_zl_observado] == 1L,
  observed_scores[cluster_id == "b" & dia_objetivo == as.Date("2026-10-05"),
    estado_observacion_zl] == "no_observado",
  is.na(observed_scores[
    cluster_id == "b" & dia_objetivo == as.Date("2026-10-05"),
    problema_zl_observado
  ]),
  is.na(observed_scores[
    dia_objetivo == as.Date("2026-10-07"),
    hay_zl_visita_efectiva
  ][[1L]])
)

outside_score <- data.table::copy(observations)
outside_score[, cluster_id := "sin_score"]
observed_with_outside <- rf_apply_zl_observations(
  scores,
  data.table::rbindlist(list(observations, outside_score)),
  as.Date("2026-10-06")
)
stopifnot(
  nrow(observed_with_outside) == nrow(scores),
  observed_with_outside[
    cluster_id == "a" & dia_objetivo == as.Date("2026-10-05"),
    hay_zl_visita_efectiva
  ] == 1L
)

temporary <- tempfile("observados_zl_store_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = temporary)
first <- rf_write_zl_observations(
  store, observations, as.Date("2026-10-06"), "fixture",
  file.path(temporary, "cache_1")
)
second <- rf_write_zl_observations(
  store, observations, as.Date("2026-10-06"), "fixture",
  file.path(temporary, "cache_2")
)
readback <- rf_read_zl_observations(
  store, as.Date("2026-10-01"), as.Date("2026-10-06"),
  file.path(temporary, "cache_3")
)
stopifnot(
  first$status == "activada",
  second$status == "sin_cambios",
  identical(first$version_id, second$version_id),
  nrow(readback) == 1L,
  readback$cluster_id == "a"
)

source_publication <- file.path(temporary, "publicacion_fuente")
dir.create(source_publication)
publication_days <- as.Date(c("2026-10-05", "2026-10-07"))
make_zl_scores <- function(day) {
  data.table::data.table(
    cluster_id = c("a", "b"), dia_objetivo = day,
    modelo_id = "zl_problema", version_modelo = "zl_v1",
    version_cluster = "v1", pred_prob = c(0.8, 0.2),
    ranking_dia = 1:2, percentil_riesgo = c(0.5, 1),
    estado_prediccion = "generada",
    estado_periodo_app = if (day <= as.Date("2026-10-06")) {
      "historico_cerrado"
    } else {
      "validacion_actualizacion"
    },
    estado_observacion = "pendiente_validacion",
    tuvo_reclamo_observado = NA_integer_,
    n_reclamos_observado = NA_integer_,
    hay_zl_visita_efectiva = NA_integer_,
    problema_zl_observado = NA_integer_,
    n_zl_problema_comparable = NA_integer_,
    estado_observacion_zl = "pendiente",
    timestamp_ejecucion = as.POSIXct("2026-10-08 12:00:00",
      tz = "America/Montevideo")
  )
}
for (day_text in as.character(publication_days)) {
  day <- as.Date(day_text)
  partition <- rf_app_partition_path(source_publication, day,
    "zl_problema")
  dir.create(partition, recursive = TRUE)
  scores <- make_zl_scores(day)
  stored_columns <- setdiff(names(scores), c("dia_objetivo", "modelo_id"))
  arrow::write_parquet(
    scores[, ..stored_columns],
    file.path(partition, "part-00000.parquet")
  )
}
saveRDS(list(
  publication_id = "fuente", status = "ready",
  operational_day = "2026-10-07",
  dates = as.character(publication_days), detail_rows = 4L,
  provenance = list(scoring_zl = "zl_v1"), label = "fixture"
), file.path(source_publication, "publicacion.rds"))

# Una vista abierta es deliberadamente lazy: comprobar que el actualizador
# materializa tambien las particiones antes de copiar la publicacion.
publication_store_root <- file.path(temporary, "publication_store")
publication_files <- list.files(source_publication, recursive = TRUE,
  full.names = FALSE)
published_paths <- file.path(publication_store_root, "versions", "fuente",
  publication_files)
invisible(lapply(unique(dirname(published_paths)), dir.create,
  recursive = TRUE, showWarnings = FALSE))
stopifnot(all(file.copy(
  file.path(source_publication, publication_files), published_paths
)))
publication_inventory <- list(files = data.frame(
  path = gsub("\\\\", "/", publication_files),
  bytes = as.numeric(file.info(file.path(source_publication,
    publication_files))$size),
  md5 = unname(tools::md5sum(file.path(source_publication,
    publication_files))),
  stringsAsFactors = FALSE
))
lazy_root <- file.path(temporary, "lazy_publication")
dir.create(lazy_root)
lazy_view <- list(
  id = "fuente", inventory = publication_inventory, root = lazy_root,
  store = list(backend = "local", root = publication_store_root)
)
invisible(rf_materialize_app_view(lazy_view))
stopifnot(file.exists(file.path(lazy_root,
  "historico/detalle_cluster_dia/dia_objetivo=2026-10-05",
  "modelo_id=zl_problema/part-00000.parquet")))

refreshed_publication <- file.path(temporary, "publicacion_observada")
refreshed <- rf_refresh_app_observations(
  store, source_publication, refreshed_publication,
  file.path(temporary, "cache_refresh")
)
closed_partition <- rf_read_app_partition(
  rf_app_partition_path(refreshed_publication, as.Date("2026-10-05"),
    "zl_problema"),
  as.Date("2026-10-05"), "zl_problema"
)
pending_partition <- rf_read_app_partition(
  rf_app_partition_path(refreshed_publication, as.Date("2026-10-07"),
    "zl_problema"),
  as.Date("2026-10-07"), "zl_problema"
)
refreshed_manifest <- readRDS(file.path(refreshed_publication,
  "publicacion.rds"))
stopifnot(
  refreshed$updated_days == 1L,
  closed_partition[cluster_id == "a", hay_zl_visita_efectiva] == 1L,
  closed_partition[cluster_id == "a", problema_zl_observado] == 1L,
  closed_partition[cluster_id == "b", estado_observacion_zl] ==
    "no_observado",
  all(is.na(pending_partition$hay_zl_visita_efectiva)),
  identical(closed_partition$pred_prob, c(0.8, 0.2)),
  identical(refreshed_manifest$provenance$observations_zl,
    first$version_id)
)

cat("OBSERVADOS_ZL_OK\n")
