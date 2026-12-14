# Construye ventanas de historia excluyendo el dia objetivo.  Entradas y parametros:
# ver firma; tablas en memoria y referencia explicita.  Salida: tabla o lista de
# derivados; no escribe archivos ni consulta servicios.  Procedencia:
# funciones/construir_features_historicas_cluster_dia.R; migracion R04.

construir_features_historicas_cluster_dia <- function(base_cluster_dia, ventanas_dias = c(7L,
  30L), rezago_reclamos_dias = 1L) {
  data.table::setDT(base_cluster_dia)

  cols_req <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo")
  if (!all(cols_req %in% names(base_cluster_dia))) {
    stop("base_cluster_dia debe tener columnas: ", paste(cols_req, collapse = ", "))
  }

  base <- data.table::copy(base_cluster_dia)
  base[, dia := data.table::as.IDate(dia)]
  data.table::setorder(base, cluster_id, dia)

  base[, cluster_existente_dia := n_contenedores_activos >= 1L]

  rango_dias <- seq(min(base$dia, na.rm = TRUE), max(base$dia, na.rm = TRUE), by = "day")
  cluster_dias <- data.table::CJ(cluster_id = unique(base$cluster_id), dia = rango_dias,
    unique = TRUE)

  hist <- base[cluster_dias, on = .(cluster_id, dia)][, .(cluster_id, dia, n_reclamos_hist = data.table::fifelse(is.na(n_reclamos),
    0, n_reclamos), tuvo_reclamo_hist = data.table::fifelse(is.na(tuvo_reclamo), FALSE,
    tuvo_reclamo), cluster_existente_hist = data.table::fifelse(is.na(cluster_existente_dia),
    FALSE, cluster_existente_dia))]

  data.table::setorder(hist, cluster_id, dia)
  hist[, n_reclamos_lag1 := data.table::shift(n_reclamos_hist, rezago_reclamos_dias, fill = 0), by = cluster_id]
  hist[, tuvo_reclamo_lag1 := data.table::shift(tuvo_reclamo_hist, rezago_reclamos_dias, fill = FALSE),
    by = cluster_id]

  hist[, reclamos_previos := n_reclamos_lag1]
  hist[, tuvo_previos := as.integer(tuvo_reclamo_lag1),
    by = cluster_id]
  hist[, existente_previos := as.integer(data.table::shift(cluster_existente_hist, 1L,
    fill = FALSE)), by = cluster_id]
  hist[, dias_historia_observada_cluster := cumsum(existente_previos), by = cluster_id]

  for (ventana in ventanas_dias) {
    col_sum <- paste0("n_reclamos_sum_", ventana, "d")
    col_tuvo <- paste0("tuvo_reclamo_sum_", ventana, "d")
    col_dias <- paste0("dias_cluster_existente_", ventana, "d")
    col_pct <- paste0("pct_dias_cluster_existente_", ventana, "d")

    hist[, (col_sum) := {
      acumulado <- cumsum(reclamos_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]

    hist[, (col_tuvo) := {
      acumulado <- cumsum(tuvo_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]

    hist[, (col_dias) := {
      acumulado <- cumsum(existente_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]

    hist[, (col_pct) := get(col_dias)/ventana]
  }

  hist[, dias_desde_ultimo_reclamo := {
    dia_entero <- as.integer(dia)
    dias_reclamo_previos <- data.table::shift(data.table::fifelse(tuvo_reclamo_hist,
      dia_entero, NA_integer_), rezago_reclamos_dias)
    ultimo_reclamo <- data.table::nafill(dias_reclamo_previos, type = "locf")
    as.numeric(dia_entero - ultimo_reclamo)
  }, by = cluster_id]
  hist[, sin_reclamo_previo_observado := is.na(dias_desde_ultimo_reclamo)]
  hist[, dias_desde_ultimo_reclamo_o_inicio := data.table::fifelse(sin_reclamo_previo_observado,
    dias_historia_observada_cluster, dias_desde_ultimo_reclamo)]

  cols_hist <- c("n_reclamos_lag1", "tuvo_reclamo_lag1", "dias_desde_ultimo_reclamo", "sin_reclamo_previo_observado",
    "dias_historia_observada_cluster", "dias_desde_ultimo_reclamo_o_inicio", unlist(lapply(ventanas_dias,
      function(ventana) {
        c(paste0("n_reclamos_sum_", ventana, "d"), paste0("tuvo_reclamo_sum_", ventana,
          "d"), paste0("dias_cluster_existente_", ventana, "d"), paste0("pct_dias_cluster_existente_",
          ventana, "d"))
      })))

  base <- hist[base, on = .(cluster_id, dia)][, c(cols_hist, names(base)), with = FALSE]

  base[, anio := as.integer(format(dia, "%Y"))]
  base[, anio_mes := as.integer(format(dia, "%Y%m"))]

  resumen <- data.table::rbindlist(list(data.table::data.table(metrica = "filas_features_cluster_dia",
    valor = nrow(base)), data.table::data.table(metrica = "clusters", valor = data.table::uniqueN(base$cluster_id)),
    data.table::data.table(metrica = "dias", valor = data.table::uniqueN(base$dia)),
    data.table::data.table(metrica = "cluster_dia_con_reclamo", valor = sum(base$tuvo_reclamo)),
    data.table::data.table(metrica = "reclamos", valor = sum(base$n_reclamos)), data.table::data.table(metrica = "features_historicas",
      valor = length(ventanas_dias) * 4L + 6L)))

  list(features_cluster_dia = base, resumen = resumen)
}

# Construye solo las features de un bloque nuevo usando estado y contexto de la
# base previa. No recalcula ni modifica las features historicas ya emitidas.
construir_features_historicas_incrementales <- function(base_previa, base_nueva,
  ventanas_dias = c(7L, 30L), rezago_reclamos_dias = 2L,
  estado_previo = NULL) {
  previa <- data.table::copy(data.table::as.data.table(base_previa))
  nueva <- data.table::copy(data.table::as.data.table(base_nueva))
  requeridas <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos")
  if (!all(requeridas %in% names(previa)) || !all(requeridas %in% names(nueva))) {
    stop("Bases previa o nueva incompletas para features incrementales")
  }
  previa[, dia := data.table::as.IDate(dia)]
  nueva[, dia := data.table::as.IDate(dia)]
  previa[, cluster_existente_dia := n_contenedores_activos >= 1L]
  nueva[, cluster_existente_dia := n_contenedores_activos >= 1L]
  desde <- min(nueva$dia)
  hasta <- max(nueva$dia)
  if (max(previa$dia) != desde - 1L || anyDuplicated(nueva, by = c("cluster_id", "dia"))) {
    stop("El bloque nuevo no continua de forma unica a la base previa")
  }

  contexto_dias <- max(as.integer(ventanas_dias)) + as.integer(rezago_reclamos_dias)
  contexto_desde <- desde - contexto_dias
  if (!is.null(estado_previo)) {
    mismo_corte <- isTRUE(as.Date(estado_previo$processed_through) ==
      as.Date(desde - 1L))
    mismo_contexto <- isTRUE(as.Date(estado_previo$contexto_desde) ==
      as.Date(contexto_desde))
    if (!mismo_corte || !mismo_contexto) {
      stop("Estado previo de features incompatible con el bloque")
    }
  }
  clusters <- sort(unique(c(previa$cluster_id, nueva$cluster_id)))
  calendario <- data.table::CJ(cluster_id = clusters,
    dia = seq(contexto_desde, hasta, by = "day"), unique = TRUE)
  columnas_contexto <- c(requeridas, "cluster_existente_dia")
  base_contexto <- data.table::rbindlist(list(
    previa[dia >= contexto_desde, ..columnas_contexto],
    nueva[, ..columnas_contexto]), use.names = TRUE, fill = FALSE)
  base_contexto[, cluster_existente_dia := n_contenedores_activos >= 1L]
  hist <- base_contexto[calendario, on = .(cluster_id, dia)][, .(
    cluster_id, dia,
    n_reclamos_hist = data.table::fifelse(is.na(n_reclamos), 0, n_reclamos),
    tuvo_reclamo_hist = data.table::fifelse(is.na(tuvo_reclamo), FALSE, tuvo_reclamo),
    cluster_existente_hist = data.table::fifelse(is.na(cluster_existente_dia),
      FALSE, cluster_existente_dia)
  )]
  data.table::setorder(hist, cluster_id, dia)
  hist[, `:=`(
    n_reclamos_lag1 = data.table::shift(n_reclamos_hist,
      rezago_reclamos_dias, fill = 0),
    tuvo_reclamo_lag1 = data.table::shift(tuvo_reclamo_hist,
      rezago_reclamos_dias, fill = FALSE)
  ), by = cluster_id]
  hist[, `:=`(
    reclamos_previos = n_reclamos_lag1,
    tuvo_previos = as.integer(tuvo_reclamo_lag1),
    existente_previos = as.integer(data.table::shift(cluster_existente_hist,
      1L, fill = FALSE))
  ), by = cluster_id]

  historia_anterior <- if (is.null(estado_previo)) {
    previa[dia < contexto_desde & n_contenedores_activos >= 1L,
      .(historia_anterior = .N), by = cluster_id]
  } else {
    data.table::copy(data.table::as.data.table(estado_previo$historia_anterior))
  }
  hist <- historia_anterior[hist, on = "cluster_id"]
  hist[is.na(historia_anterior), historia_anterior := 0L]
  hist[, dias_historia_observada_cluster := historia_anterior +
    cumsum(existente_previos), by = cluster_id]

  for (ventana in ventanas_dias) {
    col_sum <- paste0("n_reclamos_sum_", ventana, "d")
    col_tuvo <- paste0("tuvo_reclamo_sum_", ventana, "d")
    col_dias <- paste0("dias_cluster_existente_", ventana, "d")
    col_pct <- paste0("pct_dias_cluster_existente_", ventana, "d")
    hist[, (col_sum) := {
      acumulado <- cumsum(reclamos_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]
    hist[, (col_tuvo) := {
      acumulado <- cumsum(tuvo_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]
    hist[, (col_dias) := {
      acumulado <- cumsum(existente_previos)
      acumulado - data.table::shift(acumulado, ventana, fill = 0)
    }, by = cluster_id]
    hist[, (col_pct) := get(col_dias) / ventana]
  }

  ultimo_anterior <- if (is.null(estado_previo)) {
    previa[dia < contexto_desde & tuvo_reclamo == TRUE,
      .(ultimo_reclamo_anterior = max(as.integer(dia))), by = cluster_id]
  } else {
    data.table::copy(data.table::as.data.table(estado_previo$ultimo_anterior))
  }
  hist <- ultimo_anterior[hist, on = "cluster_id"]
  hist[, dia_reclamo_rezagado := data.table::shift(data.table::fifelse(
    tuvo_reclamo_hist, as.integer(dia), NA_integer_), rezago_reclamos_dias),
    by = cluster_id]
  hist[, ultimo_reclamo := data.table::nafill(dia_reclamo_rezagado, type = "locf"),
    by = cluster_id]
  hist[is.na(ultimo_reclamo), ultimo_reclamo := ultimo_reclamo_anterior]
  hist[, dias_desde_ultimo_reclamo := as.numeric(as.integer(dia) - ultimo_reclamo)]
  hist[, sin_reclamo_previo_observado := is.na(dias_desde_ultimo_reclamo)]
  hist[, dias_desde_ultimo_reclamo_o_inicio := data.table::fifelse(
    sin_reclamo_previo_observado, dias_historia_observada_cluster,
    dias_desde_ultimo_reclamo)]

  cols_hist <- c("n_reclamos_lag1", "tuvo_reclamo_lag1",
    "dias_desde_ultimo_reclamo", "sin_reclamo_previo_observado",
    "dias_historia_observada_cluster", "dias_desde_ultimo_reclamo_o_inicio",
    unlist(lapply(ventanas_dias, function(ventana) c(
      paste0("n_reclamos_sum_", ventana, "d"),
      paste0("tuvo_reclamo_sum_", ventana, "d"),
      paste0("dias_cluster_existente_", ventana, "d"),
      paste0("pct_dias_cluster_existente_", ventana, "d")
    ))))
  nuevas <- hist[nueva, on = .(cluster_id, dia)][,
    c(cols_hist, names(nueva)), with = FALSE]
  nuevas[, `:=`(
    anio = as.integer(format(dia, "%Y")),
    anio_mes = as.integer(format(dia, "%Y%m"))
  )]
  nuevas[]
}

# Resume la base necesaria para continuar features sin releer todo el historico.
construir_estado_features_incrementales <- function(base, processed_through,
  estado_previo = NULL, contexto_dias = 32L) {
  nueva <- data.table::copy(data.table::as.data.table(base))
  columnas <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos")
  if (!all(columnas %in% names(nueva))) stop("Base incompleta para estado de features")
  nueva <- nueva[, ..columnas]
  nueva[, dia := data.table::as.IDate(dia)]
  processed_through <- data.table::as.IDate(processed_through)
  contexto_desde <- processed_through - contexto_dias + 1L

  if (is.null(estado_previo)) {
    combinada <- nueva
    historia <- combinada[dia < contexto_desde & n_contenedores_activos >= 1L,
      .(historia_anterior = .N), by = cluster_id]
    ultimo <- combinada[dia < contexto_desde & tuvo_reclamo == TRUE,
      .(ultimo_reclamo_anterior = max(as.integer(dia))), by = cluster_id]
  } else {
    anterior <- data.table::copy(data.table::as.data.table(estado_previo$base_contexto))
    anterior[, dia := data.table::as.IDate(dia)]
    combinada <- data.table::rbindlist(list(anterior, nueva), use.names = TRUE)
    descartada <- combinada[dia < contexto_desde]
    historia_partes <- data.table::rbindlist(list(
      data.table::copy(data.table::as.data.table(estado_previo$historia_anterior)),
      descartada[n_contenedores_activos >= 1L,
        .(historia_anterior = .N), by = cluster_id]
    ), use.names = TRUE, fill = TRUE)
    historia <- if (nrow(historia_partes)) historia_partes[,
      .(historia_anterior = sum(historia_anterior)), by = cluster_id] else
      data.table::data.table(cluster_id = character(), historia_anterior = integer())
    ultimo_partes <- data.table::rbindlist(list(
      data.table::copy(data.table::as.data.table(estado_previo$ultimo_anterior)),
      descartada[tuvo_reclamo == TRUE,
        .(ultimo_reclamo_anterior = max(as.integer(dia))), by = cluster_id]
    ), use.names = TRUE, fill = TRUE)
    ultimo <- if (nrow(ultimo_partes)) ultimo_partes[,
      .(ultimo_reclamo_anterior = max(ultimo_reclamo_anterior, na.rm = TRUE)),
      by = cluster_id] else data.table::data.table(cluster_id = character(),
        ultimo_reclamo_anterior = integer())
  }
  contexto <- combinada[dia >= contexto_desde & dia <= processed_through]
  data.table::setorder(contexto, cluster_id, dia)
  list(processed_through = as.Date(processed_through),
    contexto_desde = as.Date(contexto_desde), base_contexto = contexto,
    historia_anterior = historia, ultimo_anterior = ultimo)
}
