# Resume la memoria histórica COM a partir de features diarios preparados.
# Entrada: features hasta fecha_estado y corte contractual de reclamos.
# Salida: una fila por cluster con acumulados y recencia.
rf_build_com_state <- function(features, fecha_estado, fecha_reclamos_cerrada_hasta) {
  required <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo", "n_contenedores_activos")
  missing <- setdiff(required, names(features))
  if (length(missing)) {
    stop("Faltan columnas para estado COM: ", paste(missing, collapse = ", "))
  }

  state_day <- data.table::as.IDate(fecha_estado)
  closed_day <- data.table::as.IDate(fecha_reclamos_cerrada_hasta)
  if (length(state_day) != 1L || is.na(state_day) || length(closed_day) != 1L || is.na(closed_day) ||
      closed_day > state_day) stop("Fechas de estado COM invalidas")

  daily <- data.table::copy(data.table::as.data.table(features))
  daily[, dia := data.table::as.IDate(dia)]
  daily <- daily[dia <= state_day]
  if (!nrow(daily)) {
    stop("No hay historia disponible para construir estado COM")
  }
  if (anyDuplicated(daily[, .(cluster_id, dia)])) {
    stop("Historia diaria COM duplicada")
  }
  daily[, cluster_existente := n_contenedores_activos > 0L]
  daily[is.na(cluster_existente), cluster_existente := FALSE]
  daily[, n_reclamos_estado := data.table::fifelse(is.na(n_reclamos), 0L, as.integer(n_reclamos))]
  daily[, reclamo_estado := !is.na(tuvo_reclamo) & as.logical(tuvo_reclamo)]

  state <- daily[, {
    observed_days <- dia[cluster_existente]
    closed_claim_days <- dia[reclamo_estado & dia <= closed_day]
    last_claim <- if (length(closed_claim_days)) {
      max(closed_claim_days)
    } else {
      data.table::as.IDate(NA)
    }
    history_days <- length(observed_days)
    no_claim <- is.na(last_claim)
    list(
      fecha_estado = state_day,
      fecha_reclamos_cerrada_hasta = closed_day,
      fecha_inicio_observacion_cluster = if (history_days) {
        min(observed_days)
      } else {
        data.table::as.IDate(NA)
      },
      dias_historia_observada_cluster = as.integer(history_days),
      fecha_ultimo_reclamo_cerrado = last_claim,
      sin_reclamo_previo_observado = no_claim,
      dias_desde_ultimo_reclamo_o_inicio = if (no_claim) {
        as.numeric(history_days)
      } else {
        as.numeric(state_day - last_claim)
      },
      n_reclamos_acumulados = as.integer(sum(n_reclamos_estado[dia <= closed_day], na.rm = TRUE)),
      dias_con_reclamo_acumulados = as.integer(sum(reclamo_estado & dia <= closed_day, na.rm = TRUE)),
      cluster_activo_fecha_estado = any(cluster_existente[dia == state_day]),
      n_contenedores_activos_fecha_estado = {
        active_counts <- n_contenedores_activos[dia == state_day]
        if (length(active_counts) && any(!is.na(active_counts))) {
          max(active_counts, na.rm = TRUE)
        } else {
          NA_integer_
        }
      },
      version_cluster = if ("version_cluster" %in% names(.SD)) {
        as.character(version_cluster[which.max(!is.na(version_cluster))])
      } else {
        NA_character_
      }
    )
  }, by = cluster_id]

  state[, dias_desde_ultimo_reclamo_o_inicio_trunc_90 := pmin(dias_desde_ultimo_reclamo_o_inicio, 90)]
  state[, historia_observada_7_29 := dias_historia_observada_cluster >= 7L & dias_historia_observada_cluster <= 29L]
  state[, historia_observada_30_89 := dias_historia_observada_cluster >= 30L & dias_historia_observada_cluster <= 89L]
  state[, historia_observada_90_179 := dias_historia_observada_cluster >= 90L & dias_historia_observada_cluster <= 179L]
  state[, historia_observada_180_mas := dias_historia_observada_cluster >= 180L]
  data.table::setorder(state, cluster_id)
  state
}

# Avanza el estado persistido usando solo dias posteriores a su cierre/estado.
rf_update_com_state <- function(previous, features, fecha_estado,
    fecha_reclamos_cerrada_hasta) {
  previous <- data.table::copy(data.table::as.data.table(previous))
  daily <- data.table::copy(data.table::as.data.table(features))
  required_state <- c("cluster_id", "fecha_estado",
    "fecha_reclamos_cerrada_hasta", "fecha_inicio_observacion_cluster",
    "dias_historia_observada_cluster", "fecha_ultimo_reclamo_cerrado",
    "n_reclamos_acumulados", "dias_con_reclamo_acumulados",
    "version_cluster")
  required_daily <- c("cluster_id", "dia", "n_reclamos", "tuvo_reclamo",
    "n_contenedores_activos", "version_cluster")
  if (length(setdiff(required_state, names(previous))) ||
      length(setdiff(required_daily, names(daily)))) {
    stop("Estado o bloque COM incompleto para avance incremental")
  }
  previous_day <- unique(data.table::as.IDate(previous$fecha_estado))
  previous_closed <- unique(data.table::as.IDate(
    previous$fecha_reclamos_cerrada_hasta))
  state_day <- data.table::as.IDate(fecha_estado)
  closed_day <- data.table::as.IDate(fecha_reclamos_cerrada_hasta)
  if (length(previous_day) != 1L || length(previous_closed) != 1L ||
      anyNA(c(previous_day, previous_closed, state_day, closed_day)) ||
      state_day < previous_day || closed_day < previous_closed ||
      closed_day > state_day) {
    stop("Fechas incompatibles para avance de estado COM")
  }
  daily[, dia := data.table::as.IDate(dia)]
  if (anyDuplicated(daily[, .(cluster_id, dia)])) {
    stop("Bloque incremental COM duplicado")
  }
  clusters <- sort(unique(c(previous$cluster_id, daily$cluster_id)))
  state <- data.table::rbindlist(lapply(clusters, function(cluster) {
    old <- previous[cluster_id == cluster]
    rows <- daily[cluster_id == cluster]
    active <- data.table::copy(rows)
    active[is.na(n_contenedores_activos), n_contenedores_activos := 0L]
    history_new <- active[dia > previous_day & dia <= state_day &
      n_contenedores_activos > 0L]
    closed_new <- active[dia > previous_closed & dia <= closed_day]
    current <- active[dia == state_day]
    old_start <- if (nrow(old)) as.Date(old$fecha_inicio_observacion_cluster[[1L]]) else as.Date(NA)
    new_start <- if (nrow(history_new)) as.Date(min(history_new$dia)) else as.Date(NA)
    starts <- c(old_start, new_start)
    start <- if (all(is.na(starts))) as.Date(NA) else min(starts, na.rm = TRUE)
    old_last <- if (nrow(old)) as.Date(old$fecha_ultimo_reclamo_cerrado[[1L]]) else as.Date(NA)
    new_claims <- closed_new[!is.na(tuvo_reclamo) & tuvo_reclamo == TRUE]
    new_last <- if (nrow(new_claims)) as.Date(max(new_claims$dia)) else as.Date(NA)
    lasts <- c(old_last, new_last)
    last <- if (all(is.na(lasts))) as.Date(NA) else max(lasts, na.rm = TRUE)
    history_days <- (if (nrow(old)) old$dias_historia_observada_cluster[[1L]] else 0L) +
      nrow(history_new)
    no_claim <- is.na(last)
    list(
      cluster_id = cluster,
      fecha_estado = as.Date(state_day),
      fecha_reclamos_cerrada_hasta = as.Date(closed_day),
      fecha_inicio_observacion_cluster = start,
      dias_historia_observada_cluster = as.integer(history_days),
      fecha_ultimo_reclamo_cerrado = last,
      sin_reclamo_previo_observado = no_claim,
      dias_desde_ultimo_reclamo_o_inicio = if (no_claim) {
        as.numeric(history_days)
      } else {
        as.numeric(state_day - data.table::as.IDate(last))
      },
      n_reclamos_acumulados = as.integer(
        (if (nrow(old)) old$n_reclamos_acumulados[[1L]] else 0L) +
          sum(closed_new$n_reclamos, na.rm = TRUE)),
      dias_con_reclamo_acumulados = as.integer(
        (if (nrow(old)) old$dias_con_reclamo_acumulados[[1L]] else 0L) +
          sum(!is.na(closed_new$tuvo_reclamo) & closed_new$tuvo_reclamo)),
      cluster_activo_fecha_estado = nrow(current) > 0L &&
        any(current$n_contenedores_activos > 0L, na.rm = TRUE),
      n_contenedores_activos_fecha_estado = if (nrow(current) &&
          any(!is.na(current$n_contenedores_activos))) {
        max(current$n_contenedores_activos, na.rm = TRUE)
      } else NA_integer_,
      version_cluster = if (nrow(current)) {
        as.character(current$version_cluster[[1L]])
      } else if (nrow(old)) as.character(old$version_cluster[[1L]]) else NA_character_
    )
  }), use.names = TRUE, fill = FALSE)
  state[, `:=`(
    dias_desde_ultimo_reclamo_o_inicio_trunc_90 =
      pmin(dias_desde_ultimo_reclamo_o_inicio, 90),
    historia_observada_7_29 = dias_historia_observada_cluster >= 7L &
      dias_historia_observada_cluster <= 29L,
    historia_observada_30_89 = dias_historia_observada_cluster >= 30L &
      dias_historia_observada_cluster <= 89L,
    historia_observada_90_179 = dias_historia_observada_cluster >= 90L &
      dias_historia_observada_cluster <= 179L,
    historia_observada_180_mas = dias_historia_observada_cluster >= 180L
  )]
  data.table::setorder(state, cluster_id)
  state
}
