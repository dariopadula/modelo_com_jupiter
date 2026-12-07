# Prueba modo operativo fuera de split y publicacion versionada A0/P3.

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
source(file.path(root, "R/features/agregado_receta.R"))
source(file.path(root, "R/operacion/scoring_agregado_versionado.R"))

days <- seq(data.table::as.IDate("2026-06-01"),
  data.table::as.IDate("2026-10-08"), by = "day")
features <- data.table::CJ(cluster_id = c("a", "b"), dia = days)
features[, `:=`(version_cluster = "v1", cluster_existente_dia = TRUE,
  tuvo_reclamo = as.integer(seq_len(.N) %% 5L == 0L),
  mean_tiempo_desde_ultimo_levante_pred = 3,
  mean_levante_periodo = 2, mean_ratio_tiempo_periodo_pred = 1.5)]
features[dia == max(dia), tuvo_reclamo := NA_integer_]
geography <- data.table::data.table(version_cluster = "v1",
  cluster_id = c("a", "b"), barrio = c("A", "B"), segmento = c("1", "2"))
calendar <- list(train = integer(), valid = integer(), test = integer())
default_prepared <- rf_build_aggregate(features, geography, calendar,
  as.Date(character()))
stopifnot(nrow(default_prepared$p3_base) == 0L)
prepared <- rf_build_aggregate(features, geography, calendar, as.Date(character()),
  include_outside_split = TRUE)
target <- prepared$p3_base[dia_objetivo == max(days)]
stopifnot(nrow(target) == 2L, all(target$split_modelo == "fuera_split"),
  all(is.na(target$observado)))

temporary <- tempfile("scoring_agregado_test_")
dir.create(temporary)
on.exit(unlink(temporary, recursive = TRUE), add = TRUE)
store <- list(backend = "local", root = file.path(temporary, "store"))
dir.create(store$root)
segment <- data.table::data.table(dia_objetivo = max(days), barrio = c("A", "B"),
  segmento = c("1", "2"), observado = NA_real_, predicho_segmento = c(0.4, 0.6))
neighborhood <- data.table::data.table(dia_objetivo = max(days),
  barrio = c("A", "B"), observado = NA_real_, predicho = c(0.4, 0.6),
  n_clusters = 1L)
city <- data.table::data.table(dia_objetivo = max(days), observado = NA_real_,
  predicho = 1, n_clusters = 2L)
plan <- list(day = as.Date(max(days)), context_from = as.Date(min(days)),
  processed = list(manifest = list(version_id = "procesado_fixture")),
  model = list(descriptor = list(model_version = "a0_p3_compacto_r07",
    cluster_version = "v1")),
  references = list(manifest = list(reference_version = "referencias_fixture")))
active <- rf_write_aggregate_scoring(store,
  list(segmento = segment, barrio = neighborhood, montevideo = city), plan,
  file.path(temporary, "cache"))

stopifnot(identical(active$manifest$state_day, "2026-10-08"),
  identical(active$manifest$processed_version_id, "procesado_fixture"),
  file.exists(file.path(store$root, "scoring/agregado/current.json")))
cat("SCORING_AGREGADO_VERSIONADO_OK\n")
