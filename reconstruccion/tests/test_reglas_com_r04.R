# Casos de negocio independientes de datos grandes o conexiones.
all_args <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", all_args, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
.libPaths(c("C:/Users/dario/AppData/Local/R/win-library/4.5", .libPaths()))
source(file.path(root, "R/ingesta/cargar_componentes.R"))
rf_load_com_components(root)
source(file.path(root, "R/features/com_receta.R"))
source(file.path(root, "tests/fixtures/datos_com.R"))
Sys.setenv(TZ = "America/Montevideo")
fixture <- rf_fixture_com()
count <- 0L
# Registra una asercion de negocio satisfactoria.  Entrada: expresion logica. Salida:
# contador actualizado o fallo de prueba.
check <- function(value) {
  stopifnot(isTRUE(value))
  count <<- count + 1L
}

# El lector acepta tanto particiones Hive como Parquet canonico con anio_mes.
local({
  temporary <- tempfile("r04_raw_reader_", tmpdir = file.path(root, "runtime"))
  dir.create(temporary)
  on.exit(unlink(temporary, recursive = TRUE))

  raw <- data.frame(id = c("a", "b"), anio_mes = c(202601, 202602))
  partitioned <- file.path(temporary, "partitioned")
  canonical <- file.path(temporary, "canonical", "anio_mes=202601")
  arrow::write_dataset(raw, partitioned, partitioning = "anio_mes")
  dir.create(canonical, recursive = TRUE)
  arrow::write_parquet(raw[1L, ], file.path(canonical, "part.parquet"))

  from_partition <- rf_read_raw_parquet(partitioned)
  from_filtered <- rf_read_raw_parquet(partitioned, 202602L)
  from_canonical <- rf_read_raw_parquet(dirname(canonical))
  check(nrow(from_partition) == 2L && setequal(from_partition$anio_mes, raw$anio_mes))
  check(nrow(from_filtered) == 1L && from_filtered$anio_mes[[1L]] == 202602)
  check(nrow(from_canonical) == 1L && from_canonical$anio_mes[[1L]] == 202601)
})

levante <- preparar_datos_levante(data.table::copy(fixture$raw_levante), fecha_min = fixture$from,
  fecha_max = fixture$through)
cut <- levante[dia == data.table::as.IDate("2026-01-02") & levante_contenedor_id == "C0001"]
check(format(cut$fecha_corte_prediccion, tz = "America/Montevideo") == "2026-01-02 01:00:00")
check(format(cut$fecha_ultimo_levante_pred, tz = "America/Montevideo") == "2026-01-02 00:30:00")
late_registration <- data.table::as.data.table(fixture$raw_levante)
late_registration[levante_contenedor_id == "C0001" &
    levante_fecha_levante == "2026-01-02 00:30:00", levante_fact := "2026-01-02 03:00:00"]
available <- preparar_datos_levante(late_registration, fecha_min = fixture$from,
  dia_prediccion = "2026-01-02")
check(all(available$dia == data.table::as.IDate("2026-01-02")))
check(format(available[levante_contenedor_id == "C0001"]$fecha_ultimo_levante_pred,
  tz = "America/Montevideo") == "2026-01-01 12:00:00")
check(format(available[levante_contenedor_id == "C0002"]$fecha_ultimo_levante_pred,
  tz = "America/Montevideo") == "2026-01-02 00:30:00")

# El camino por bloque debe conservar tipo, NA y valor frente a reconstruir
# cada corte con la historia completa. Incluye bordes 00:59:59/01:00:00/01:00:01,
# un registro tardio, baja/reactivacion y el cruce entre bloques.
eventos_bloque <- data.table::as.data.table(late_registration)
bordes <- eventos_bloque[1L][rep(1L, 5L)]
bordes[, `:=`(
  levante_contenedor_id = "C0003",
  levante_fecha_levante = c("2025-09-01 00:00:00", "2025-12-31 23:30:00",
    "2026-01-02 00:40:00", "2026-01-02 00:50:00", "2026-01-03 00:30:00"),
  levante_fact = c("2025-09-01 00:00:00", "2026-01-02 00:59:59",
    "2026-01-02 01:00:00", "2026-01-02 01:00:01", "2026-01-04 00:30:00"),
  levante_activo = c(1L, 0L, 1L, 0L, 1L),
  levante_periodo = 1,
  levante_longitud = 500400,
  levante_latitud = 6140000
)]
eventos_bloque <- data.table::rbindlist(list(eventos_bloque, bordes), fill = TRUE)
dias_bloque <- data.table::as.IDate(c("2026-01-02", "2026-01-03", "2026-01-04"))
normalizados <- rf_normalizar_levantes(data.table::copy(eventos_bloque),
  "America/Montevideo", "America/Montevideo")
referencia_cortes <- data.table::rbindlist(lapply(dias_bloque, function(dia_i) {
  preparar_datos_levante(normalizados, dia_prediccion = dia_i, datos_normalizados = TRUE)
}), use.names = TRUE)
bloque_cortes <- preparar_datos_levante_bloque(normalizados, dias_bloque,
  contexto_dias = 1L, datos_normalizados = TRUE)
columnas_operativas <- c("levante_contenedor_id", "dia", "fecha_corte_prediccion",
  "estado_activo_obs", "contenedor_observado_estado_dia", "contenedor_activo_dia",
  "contenedor_dia_elegible_modelo", "actividad_observada_o_inferida",
  "dias_desde_ultima_observacion_estado", "dias_total_tramo_inferido_estado",
  "levante_periodo", "x", "y", "fecha_ultimo_levante_pred",
  "tiempo_desde_ultimo_levante_pred_v2")
orden_cortes <- c("dia", "levante_contenedor_id")
data.table::setorderv(referencia_cortes, orden_cortes)
data.table::setorderv(bloque_cortes$datos, orden_cortes)
check(identical(referencia_cortes[, ..columnas_operativas],
  bloque_cortes$datos[, ..columnas_operativas]))
check(bloque_cortes$contexto$filas_contexto <= bloque_cortes$contexto$filas_entrada)
check("C0003" %in% referencia_cortes[dia == data.table::as.IDate("2026-01-02") &
  contenedor_activo_dia == TRUE, levante_contenedor_id])
check(!"C0003" %in% referencia_cortes[dia == data.table::as.IDate("2026-01-03") &
  contenedor_activo_dia == TRUE, levante_contenedor_id])
check("C0003" %in% referencia_cortes[dia == data.table::as.IDate("2026-01-04") &
  contenedor_activo_dia == TRUE, levante_contenedor_id])
eventos_offset <- data.table::as.data.table(eventos_bloque[1L, ])[rep(1L, 3L)]
eventos_offset[, levante_fact := as.POSIXct(c("2026-01-02 03:59:59",
  "2026-01-02 04:00:00", "2026-01-02 04:00:01"), tz = "UTC")]
eventos_offset[, levante_fecha_levante := levante_fact]
normalizados_offset <- rf_normalizar_levantes(eventos_offset, "America/Montevideo",
  "America/Montevideo")
corte_offset <- as.POSIXct("2026-01-02 01:00:00", tz = "America/Montevideo")
check(identical(format(normalizados_offset$fecha_fact, tz = "America/Montevideo"),
  c("2026-01-02 00:59:59", "2026-01-02 01:00:00", "2026-01-02 01:00:01")))
check(identical(normalizados_offset$fecha_fact <= corte_offset, c(TRUE, TRUE, FALSE)))
result <- rf_process_raw_com(fixture)
pilot <- fixture
pilot$pilot_prediction_day <- TRUE
later_claim <- transform(fixture$raw_com, id = "E02", fecha_de_reclamo = "2026-01-02 14:00:00")
pilot$raw_com <- rbind(pilot$raw_com, later_claim)
pilot_result <- rf_process_raw_com(pilot)
check(all(pilot_result$features_dia$dia == fixture$through))
check(!"E02" %in% pilot_result$assignments$id)
check(sum(pilot_result$features_dia$n_reclamos_lag1) == 1)
calendar_gap <- data.table::data.table(cluster_id = "A",
  dia = data.table::as.IDate(c("2026-01-01", "2026-01-03")),
  n_reclamos = c(1L, 0L), tuvo_reclamo = c(TRUE, FALSE), n_contenedores_activos = 1L)
gap_features <- construir_features_historicas_cluster_dia(calendar_gap,
  rezago_reclamos_dias = 2L)$features_cluster_dia
check(gap_features[dia == data.table::as.IDate("2026-01-03")]$n_reclamos_lag1 == 1)
initial <- fixture
initial$from <- as.Date("2026-01-02")
initial$daily_cutoffs <- TRUE
initial$levante_context_days <- 1L
initial_result <- rf_process_raw_com(initial)
initial_full <- initial
initial_full$use_levante_context <- FALSE
initial_full_result <- rf_process_raw_com(initial_full)
comparar_salida <- function(optimizada, completa, claves) {
  optimizada <- data.table::copy(optimizada)
  completa <- data.table::copy(completa)
  data.table::setorderv(optimizada, claves)
  data.table::setorderv(completa, claves)
  identical(optimizada, completa)
}
check(comparar_salida(initial_result$assignments, initial_full_result$assignments,
  c("dia", "id")))
check(comparar_salida(initial_result$base, initial_full_result$base,
  c("dia", "cluster_id")))
check(comparar_salida(initial_result$features, initial_full_result$features,
  c("dia", "cluster_id")))
check(all(sort(unique(as.Date(initial_result$base$dia))) ==
  seq(initial$from, initial$through, by = "day")))
check(identical(initial_result$processed_through, initial$through))
check(nrow(result$features) == 6L)
check(all(result$base[dia == data.table::as.IDate("2026-01-03")]$n_reclamos == 0L))
check(identical(result$cutoff_policy, "01:00_America/Montevideo_R04"))
check(all(result$features[dia == data.table::as.IDate("2026-01-01")]$dias_historia_observada_cluster ==
  0))
zero <- fixture
zero$raw_com <- fixture$raw_com[0, ]
zero_result <- rf_process_raw_com(zero)
check(nrow(zero_result$features) == 6L && all(zero_result$features$n_reclamos == 0L))

points <- data.frame(x = c(500050, 500075, 500150), y = 6140000)
assigned <- asignar_puntos_a_clusters_referencia(points, fixture$cluster_members_ref[1L,
  ])
check(identical(assigned$estado_asignacion, c("asignado", "revision", "pendiente")))
check(is.na(assigned$cluster_id_asignado[[3L]]))

day <- data.table::as.IDate("2026-01-02")
candidates <- data.table::copy(levante[dia == day])
data.table::setorder(candidates, levante_contenedor_id)
candidates[, `:=`(x = c(5e+05, 500020), y = 6140000, contenedor_activo_dia = TRUE, contenedor_dia_elegible_modelo = c(FALSE,
  TRUE))]
map <- data.table::data.table(levante_contenedor_id = c("C0001", "C0002"), x = c(5e+05, 500020),
  y = 6140000, cluster_id = c("A", "B"), version_cluster = "fixture_v1")
claim <- data.table::data.table(id = "c", dia = day, x = 5e+05, y = 6140000)
assignment <- asignar_com_a_contenedores_activos(claim, candidates, map)$asignaciones_com
check(identical(assignment$cluster_id, "B"))

history <- result$features
lagged <- aplicar_rezago_historia_reclamos(history, 2L)
changed <- data.table::copy(history)
changed[dia >= day, `:=`(n_reclamos = 999L, tuvo_reclamo = TRUE)]
lagged_changed <- aplicar_rezago_historia_reclamos(changed, 2L)
check(identical(lagged[dia == day + 1L]$n_reclamos_lag1, lagged_changed[dia == day + 1L]$n_reclamos_lag1))
check(identical(lagged[dia == day + 1L]$n_reclamos_sum_7d, lagged_changed[dia == day + 1L]$n_reclamos_sum_7d))
corrected <- data.table::copy(history)
corrected[cluster_id == "A" & dia == day - 1L, n_reclamos := n_reclamos + 1L]
corrected <- aplicar_rezago_historia_reclamos(corrected, 2L)
check(corrected[cluster_id == "A" & dia == day + 1L]$n_reclamos_lag1 == lagged[cluster_id ==
  "A" & dia == day + 1L]$n_reclamos_lag1 + 1L)
invalid <- fixture$marks
invalid$complete_through <- "2026-01-03"
check(inherits(try(rf_source_marks(invalid), silent = TRUE), "try-error"))
invalid$complete_through <- NULL
invalid["complete_through"] <- list(NULL)
check(rf_source_marks(invalid))
check(all(result$controls[dia == data.table::as.IDate("2026-01-03")]$estado_fuente == "sin_eventos"))
cat("R04_REGLAS_OK:", count, "comprobaciones\n")
