# Prepara historia diaria de levantes y sus variables predictivas a la 01:00.  Entradas
# y parametros: ver firma; tablas en memoria y referencia explicita.  Salida: tabla o
# lista de derivados; no escribe archivos ni consulta servicios.  Procedencia:
# funciones/preparar_datos_levante.R; migracion R04. Con dia_prediccion,
# devuelve solo el dia solicitado usando los registros disponibles al corte.

# Normaliza una vez los eventos de un bloque. Las fechas civiles del camino
# historico conservan su convencion; las del camino operativo usan Montevideo.
rf_normalizar_levantes <- function(datos, zona_fuente, zona_dia) {
  data.table::setDT(datos)
  datos <- datos[nchar(levante_contenedor_id) >= 5]
  if (!"levante_activo" %in% names(datos)) {
    datos[, levante_activo := NA_integer_]
  }
  cols_opcionales <- c("levante_motivo_no_levante_id", "levante_motivo_no_levante_descripcion")
  for (col in setdiff(cols_opcionales, names(datos))) {
    datos[, (col) := NA]
  }
  datos[, `:=`(fecha_levante = as.POSIXct(levante_fecha_levante, format = "%Y-%m-%d %H:%M:%OS",
      tz = zona_fuente),
    fecha_fact = as.POSIXct(levante_fact, format = "%Y-%m-%d %H:%M:%OS", tz = zona_fuente),
    levante_periodo = as.numeric(levante_periodo), levante_activo = as.integer(levante_activo))]
  datos[, `:=`(fecha = fecha_levante, dia_levante = data.table::as.IDate(fecha_levante, tz = zona_dia),
    dia_fact = data.table::as.IDate(fecha_fact, tz = zona_dia))]
  datos
}

# Reduce la historia de un bloque sin perder el estado conocido antes del
# contexto. Conserva los eventos del contexto y, por contenedor, los anclajes
# necesarios para estado, atributos y ultimo levante.
rf_contexto_levantes_bloque <- function(datos_normalizados, dias, contexto_dias = 90L,
  hora_corte_prediccion = 1) {
  dias <- sort(unique(data.table::as.IDate(dias)))
  if (!length(dias) || anyNA(dias) || length(contexto_dias) != 1L || is.na(contexto_dias) ||
      contexto_dias < 1L) {
    stop("Dias o contexto invalidos para preparar levantes por bloque")
  }

  zona_horaria <- "America/Montevideo"
  corte_inicial <- as.POSIXct(paste(dias[[1L]] - as.integer(contexto_dias), "00:00:00"),
    tz = zona_horaria) + lubridate::hours(hora_corte_prediccion)
  corte_final <- as.POSIXct(paste(dias[[length(dias)]], "00:00:00"), tz = zona_horaria) +
    lubridate::hours(hora_corte_prediccion)

  eventos <- data.table::copy(data.table::as.data.table(datos_normalizados))
  eventos[, .rf_fila_contexto := .I]
  disponibles <- eventos[!is.na(fecha_fact) & fecha_fact <= corte_final]
  dentro_contexto <- disponibles[fecha_fact >= corte_inicial |
      (!is.na(fecha_levante) & fecha_levante >= corte_inicial), .rf_fila_contexto]
  anteriores <- disponibles[fecha_fact < corte_inicial]

  data.table::setorder(anteriores, levante_contenedor_id, fecha_fact, fecha_levante)
  filas_estado <- anteriores[, .rf_fila_contexto[.N], by = levante_contenedor_id]$V1

  columnas_atributos <- c("levante_periodo", "levante_longitud", "levante_latitud",
    "levante_circuito", "levante_posicion_en_circuito", "levante_motivo_no_levante_id",
    "levante_motivo_no_levante_descripcion")
  filas_atributos <- unlist(lapply(columnas_atributos, function(columna) {
    anteriores[!is.na(get(columna)), .rf_fila_contexto[.N], by = levante_contenedor_id]$V1
  }), use.names = FALSE)
  filas_levante <- anteriores[!is.na(fecha_levante)][order(levante_contenedor_id,
    fecha_levante, fecha_fact), .rf_fila_contexto[.N], by = levante_contenedor_id]$V1

  filas_conservadas <- unique(c(dentro_contexto, filas_estado, filas_atributos, filas_levante))
  contexto <- eventos[.rf_fila_contexto %in% filas_conservadas]
  contexto[, .rf_fila_contexto := NULL]

  list(datos = contexto, filas_entrada = nrow(eventos), filas_contexto = nrow(contexto),
    memoria_entrada_bytes = as.numeric(object.size(eventos)),
    memoria_contexto_bytes = as.numeric(object.size(contexto)), corte_inicial = corte_inicial,
    corte_final = corte_final, contexto_dias = as.integer(contexto_dias))
}

# Devuelve el primer dia cuyo corte incluye cada instante.
rf_dia_disponible_corte <- function(instantes, hora_corte_prediccion = 1) {
  zona_horaria <- "America/Montevideo"
  dias <- data.table::as.IDate(instantes, tz = zona_horaria)
  cortes <- as.POSIXct(paste(dias, "00:00:00"), tz = zona_horaria) +
    lubridate::hours(hora_corte_prediccion)
  dias + as.integer(instantes > cortes)
}

# Construye la historia operativa con joins temporales. Cada evento se incorpora
# desde el primer corte que conoce fecha_fact; no reconstruye el universo por dia.
rf_preparar_levantes_cortes_vectorizados <- function(datos_normalizados, dias,
  hora_corte_prediccion = 1, umbral_gap_dias = 8, umbral_gap_max_dias = 30,
  umbral_inferencia_lejana_dias = umbral_gap_dias,
  max_dias_total_tramo_inferido_elegible = 15, multiplicador_periodo_gap = 4,
  usar_levante_activo = TRUE) {
  dias <- sort(unique(data.table::as.IDate(dias)))
  eventos <- data.table::copy(data.table::as.data.table(datos_normalizados))
  eventos <- eventos[!is.na(fecha_fact)]
  if (!length(dias) || anyNA(dias) || !nrow(eventos)) return(data.table::data.table())

  eventos[, estado_activo_evento := suppressWarnings(as.integer(levante_activo))]
  if (!usar_levante_activo || all(is.na(eventos$estado_activo_evento))) {
    eventos[, estado_activo_evento := 1L]
  } else {
    eventos[is.na(estado_activo_evento), estado_activo_evento := 1L]
  }
  eventos[, periodo_evento := suppressWarnings(as.numeric(levante_periodo))]
  eventos[, dia_disponible := rf_dia_disponible_corte(fecha_fact, hora_corte_prediccion)]
  data.table::setorder(eventos, levante_contenedor_id, dia_fact, fecha_fact, fecha_levante)

  eventos[, `:=`(
    dia_anterior_evento = data.table::shift(dia_fact),
    estado_anterior_evento = data.table::shift(estado_activo_evento),
    periodo_anterior_evento = data.table::shift(periodo_evento)
  ), by = levante_contenedor_id]
  eventos[, gap_previo_evento := as.numeric(dia_fact - dia_anterior_evento)]
  eventos[, periodo_ref_gap := data.table::fcoalesce(periodo_evento, periodo_anterior_evento)]
  eventos[, umbral_gap_evento := pmax(umbral_gap_dias,
    multiplicador_periodo_gap * periodo_ref_gap, na.rm = TRUE)]
  eventos[is.infinite(umbral_gap_evento), umbral_gap_evento := umbral_gap_dias]
  if (!is.null(umbral_gap_max_dias) && is.finite(umbral_gap_max_dias)) {
    eventos[, umbral_gap_evento := pmin(umbral_gap_evento, umbral_gap_max_dias)]
  }
  eventos[, corta_intervalo := is.na(dia_anterior_evento) | estado_activo_evento != 1L |
    estado_anterior_evento != 1L | (!is.na(gap_previo_evento) &
      gap_previo_evento > umbral_gap_evento)]
  eventos[, intervalo_num := cumsum(corta_intervalo), by = levante_contenedor_id]

  grupos_activos <- unique(eventos[estado_activo_evento == 1L,
    .(levante_contenedor_id, intervalo_num)])
  data.table::setorder(grupos_activos, levante_contenedor_id, intervalo_num)
  grupos_activos[, intervalo_actividad_n := seq_len(.N), by = levante_contenedor_id]
  grupos_activos[, intervalo_actividad_id := paste(levante_contenedor_id,
    sprintf("%03d", intervalo_actividad_n), sep = "_")]
  inicios <- eventos[estado_activo_evento == 1L,
    .(fecha_inicio_activo = min(dia_fact)),
    by = .(levante_contenedor_id, intervalo_num)]
  grupos_activos <- inicios[grupos_activos,
    on = .(levante_contenedor_id, intervalo_num)]
  eventos <- grupos_activos[eventos,
    on = .(levante_contenedor_id, intervalo_num)]

  columnas_atributos <- c("levante_periodo", "levante_longitud", "levante_latitud",
    "levante_circuito", "levante_posicion_en_circuito",
    "levante_motivo_no_levante_id", "levante_motivo_no_levante_descripcion")
  for (columna in columnas_atributos) {
    salida <- paste0(".rf_", columna)
    eventos[, (salida) := zoo::na.locf(get(columna), na.rm = FALSE),
      by = levante_contenedor_id]
  }

  estado_diario <- eventos[, .SD[.N],
    by = .(levante_contenedor_id, dia_disponible)]
  consultas <- data.table::CJ(
    levante_contenedor_id = unique(eventos$levante_contenedor_id),
    dia_objetivo = dias,
    unique = TRUE
  )
  consultas[, dia_join := dia_objetivo]
  data.table::setkey(estado_diario, levante_contenedor_id, dia_disponible)
  operativos <- estado_diario[consultas,
    on = .(levante_contenedor_id, dia_disponible = dia_join), roll = Inf]
  operativos <- operativos[!is.na(fecha_fact) & estado_activo_evento == 1L &
    dia_objetivo >= fecha_inicio_activo &
    dia_objetivo <= dia_fact + ceiling(umbral_gap_evento)]

  # Los levantes se vuelven utilizables cuando se conocen y cuando ya ocurrieron.
  levantes <- data.table::copy(eventos[!is.na(fecha_levante)])
  if (nrow(levantes)) {
    levantes[, dia_disponible_pred := pmax(
      as.integer(dia_disponible),
      as.integer(rf_dia_disponible_corte(fecha_levante, hora_corte_prediccion))
    )]

    ultimo_por_dia <- function(datos, columna_dia, columna_salida) {
      datos <- data.table::copy(datos)
      data.table::setorderv(datos,
        c("levante_contenedor_id", columna_dia, "fecha_levante", "fecha_fact"))
      datos[, .rf_fecha_levante_num := cummax(as.numeric(fecha_levante)),
        by = levante_contenedor_id]
      diario <- datos[, .SD[.N],
        by = c("levante_contenedor_id", columna_dia)]
      data.table::setnames(diario, columna_dia, "dia_join")
      diario[, (columna_salida) := as.POSIXct(.rf_fecha_levante_num,
        origin = "1970-01-01", tz = "America/Montevideo")]
      diario[, c(".rf_fecha_levante_num") := NULL]
      diario
    }

    ultimos_pred <- ultimo_por_dia(levantes, "dia_disponible_pred",
      "fecha_ultimo_levante_pred")

    # La rama historica heredada elige, dentro de cada dia de ocurrencia, el
    # levante con mayor intervalo respecto del anterior disponible.
    levantes_obs <- data.table::copy(levantes)
    data.table::setorder(levantes_obs, levante_contenedor_id, fecha_levante, fecha_fact)
    levantes_obs[, `:=`(
      .rf_id_anterior = data.table::shift(levante_contenedor_id),
      .rf_fecha_anterior = data.table::shift(fecha_levante)
    )]
    levantes_obs[, .rf_tiempo_desde_anterior := data.table::fifelse(
      levante_contenedor_id == .rf_id_anterior,
      as.numeric(difftime(fecha_levante, .rf_fecha_anterior, units = "days")),
      NA_real_
    )]
    levantes_obs <- levantes_obs[order(-.rf_tiempo_desde_anterior), .SD[1L],
      by = .(levante_contenedor_id, dia_levante)]
    levantes_obs[, dia_disponible_obs := pmax(
      as.integer(dia_disponible), as.integer(dia_levante)
    )]
    ultimos_obs <- ultimo_por_dia(levantes_obs, "dia_disponible_obs",
      "fecha_ultimo_levante")
    data.table::setkey(ultimos_pred, levante_contenedor_id, dia_join)
    data.table::setkey(ultimos_obs, levante_contenedor_id, dia_join)

    operativos[, .rf_fila_operativa := .I]
    consulta_levante <- operativos[, .(.rf_fila_operativa, levante_contenedor_id,
      dia_join = as.integer(dia_objetivo))]
    pred <- ultimos_pred[consulta_levante,
      on = .(levante_contenedor_id, dia_join), roll = Inf,
      .(.rf_fila_operativa, fecha_ultimo_levante_pred)]
    obs <- ultimos_obs[consulta_levante,
      on = .(levante_contenedor_id, dia_join), roll = Inf,
      .(.rf_fila_operativa, fecha_ultimo_levante)]
    operativos[pred, fecha_ultimo_levante_pred := i.fecha_ultimo_levante_pred,
      on = ".rf_fila_operativa"]
    operativos[obs, fecha_ultimo_levante := i.fecha_ultimo_levante,
      on = ".rf_fila_operativa"]
    operativos[, .rf_fila_operativa := NULL]
  } else {
    operativos[, `:=`(
      fecha_ultimo_levante_pred = as.POSIXct(NA),
      fecha_ultimo_levante = as.POSIXct(NA)
    )]
  }

  operativos[fecha_ultimo_levante_pred < as.POSIXct(fecha_inicio_activo),
    fecha_ultimo_levante_pred := as.POSIXct(NA)]
  operativos[fecha_ultimo_levante < as.POSIXct(fecha_inicio_activo),
    fecha_ultimo_levante := as.POSIXct(NA)]

  operativos[, `:=`(
    dia = data.table::as.IDate(dia_objetivo),
    fecha_fin_activo = data.table::as.IDate(dia_objetivo),
    fecha_fin_observada = data.table::as.IDate(dia_fact),
    estado_activo_obs = data.table::fifelse(dia_fact == dia_objetivo,
      estado_activo_evento, NA_integer_),
    contenedor_observado_estado_dia = dia_fact == dia_objetivo,
    contenedor_observado_levante_dia = !is.na(fecha_ultimo_levante) &
      data.table::as.IDate(fecha_ultimo_levante, tz = "America/Montevideo") == dia_objetivo,
    contenedor_activo_dia = TRUE,
    fecha_ultima_observacion_estado = data.table::as.IDate(dia_fact),
    fecha_siguiente_observacion_estado = data.table::as.IDate(NA),
    dias_desde_ultima_observacion_estado = as.numeric(dia_objetivo - dia_fact),
    dias_hasta_siguiente_observacion_estado = NA_real_
  )]
  operativos[, contenedor_observado_dia := contenedor_observado_estado_dia]
  operativos[, actividad_observada_o_inferida := data.table::fifelse(
    contenedor_observado_estado_dia, "observada", "inferida")]
  operativos[, dias_total_tramo_inferido_estado := data.table::fifelse(
    contenedor_observado_estado_dia, 0, dias_desde_ultima_observacion_estado)]
  operativos[, actividad_inferida_lejana := actividad_observada_o_inferida == "inferida" &
    dias_desde_ultima_observacion_estado > umbral_inferencia_lejana_dias]
  operativos[, contenedor_dia_elegible_modelo := actividad_observada_o_inferida == "observada" |
    (dias_desde_ultima_observacion_estado <= umbral_inferencia_lejana_dias &
      dias_total_tramo_inferido_estado <= max_dias_total_tramo_inferido_elegible)]

  for (columna in columnas_atributos) {
    operativos[, (columna) := get(paste0(".rf_", columna))]
  }
  operativos[, `:=`(
    levante_activo = estado_activo_evento,
    x = as.numeric(levante_longitud),
    y = as.numeric(levante_latitud),
    fecha_corte_prediccion = as.POSIXct(paste(dia_objetivo, "00:00:00"),
      tz = "America/Montevideo") + lubridate::hours(hora_corte_prediccion)
  )]
  operativos[, horas_desde_ultimo_levante := as.numeric(difftime(
    as.POSIXct(dia_objetivo) + lubridate::hours(24),
    fecha_ultimo_levante, units = "hours"))]
  operativos[, `:=`(
    tiempo_desde_ant_aj = horas_desde_ultimo_levante / 24,
    horas_desde_ultimo_levante_pred = as.numeric(difftime(
      fecha_corte_prediccion, fecha_ultimo_levante_pred, units = "hours"))
  )]
  operativos[, `:=`(
    tiempo_desde_ant_aj_v2 = tiempo_desde_ant_aj,
    tiempo_desde_ultimo_levante_pred = horas_desde_ultimo_levante_pred / 24,
    tiempo_desde_ultimo_levante_pred_v2 = horas_desde_ultimo_levante_pred / 24,
    anio = as.integer(format(dia_objetivo, "%Y")),
    anio_mes = as.integer(format(dia_objetivo, "%Y%m"))
  )]

  columnas_auxiliares <- grep("^\\.rf_|^i\\.", names(operativos), value = TRUE)
  columnas_auxiliares <- union(columnas_auxiliares,
    c("dia_objetivo", "dia_join", "estado_activo_evento", "periodo_evento",
      "dia_anterior_evento", "estado_anterior_evento", "periodo_anterior_evento",
      "gap_previo_evento", "periodo_ref_gap", "umbral_gap_evento", "corta_intervalo"))
  operativos[, (intersect(columnas_auxiliares, names(operativos))) := NULL]
  data.table::setorder(operativos, dia, levante_contenedor_id)
  operativos[]
}

# Prepara todos los cortes de un bloque sobre una sola normalizacion y un mismo
# contexto. El resultado mantiene una fila por contenedor y dia operativo.
preparar_datos_levante_bloque <- function(datos, dias, contexto_dias = 90L,
  hora_corte_prediccion = 1, usar_estado_previo = TRUE, datos_normalizados = FALSE) {
  dias <- sort(unique(data.table::as.IDate(dias)))
  if (!length(dias) || anyNA(dias)) stop("Bloque de dias invalido")

  eventos <- if (datos_normalizados) {
    data.table::copy(data.table::as.data.table(datos))
  } else {
    rf_normalizar_levantes(data.table::copy(datos), "America/Montevideo", "America/Montevideo")
  }
  contexto <- if (isTRUE(usar_estado_previo)) {
    rf_contexto_levantes_bloque(eventos, dias, contexto_dias, hora_corte_prediccion)
  } else {
    list(datos = eventos, filas_entrada = nrow(eventos), filas_contexto = nrow(eventos),
      memoria_entrada_bytes = as.numeric(object.size(eventos)),
      memoria_contexto_bytes = as.numeric(object.size(eventos)), contexto_dias = NA_integer_)
  }

  cortes <- rf_preparar_levantes_cortes_vectorizados(contexto$datos, dias,
    hora_corte_prediccion = hora_corte_prediccion)
  if (!nrow(cortes) || !setequal(unique(as.integer(cortes$dia)), as.integer(dias))) {
    stop("Sin levantes disponibles para todos los cortes del bloque")
  }
  list(datos = cortes, contexto = contexto)
}

preparar_datos_levante <- function(datos, anio_mes_objetivo = NULL, fecha_min = NULL, fecha_max = NULL,
  umbral_gap_actividad_dias = 8, umbral_gap_actividad_max_dias = 30, umbral_inferencia_lejana_dias = umbral_gap_actividad_dias,
  max_dias_total_tramo_inferido_elegible = 15, hora_corte_prediccion = 1, multiplicador_periodo_gap = 4,
  usar_levante_activo = TRUE, dia_prediccion = NULL, datos_normalizados = FALSE) {

  if (!is.null(dia_prediccion)) {
    dia_prediccion <- data.table::as.IDate(dia_prediccion)
    if (length(dia_prediccion) != 1L || is.na(dia_prediccion) || !is.null(fecha_max)) {
      stop("Indicar un solo dia de prediccion, sin fecha_max")
    }
    fecha_max <- dia_prediccion
  }

  zona_horaria <- "America/Montevideo"
  if (!datos_normalizados) {
    zona_fuente <- if (is.null(dia_prediccion)) "" else zona_horaria
    zona_dia <- if (is.null(dia_prediccion)) "UTC" else zona_horaria
    datos <- rf_normalizar_levantes(datos, zona_fuente, zona_dia)
  }

  if (!is.null(dia_prediccion)) {
    corte <- as.POSIXct(paste(dia_prediccion, "00:00:00"), tz = zona_horaria) +
      lubridate::hours(hora_corte_prediccion)
    # El registro tardio puede cambiar el ultimo levante y el estado del contenedor.
    datos <- datos[!is.na(fecha_fact) & fecha_fact <= corte]
  }

  eventos_estado <- data.table::copy(datos[!is.na(fecha_fact)])
  if (nrow(eventos_estado) == 0L) {
    return(data.table::data.table())
  }

  if (is.null(fecha_min))
    fecha_min <- min(eventos_estado$dia_fact, na.rm = TRUE)
  if (is.null(fecha_max))
    fecha_max <- max(eventos_estado$dia_fact, na.rm = TRUE)

  intervalos_actividad <- definir_intervalos_actividad_contenedor(eventos_estado, fecha_min = fecha_min,
    fecha_max = fecha_max, umbral_gap_dias = umbral_gap_actividad_dias, umbral_gap_max_dias = umbral_gap_actividad_max_dias,
    multiplicador_periodo_gap = multiplicador_periodo_gap, usar_levante_activo = usar_levante_activo)

  if (nrow(intervalos_actividad) == 0L) {
    return(data.table::data.table())
  }

  if (is.null(dia_prediccion)) {
    grilla <- intervalos_actividad[, .(dia = seq(fecha_inicio_activo, fecha_fin_activo, by = "day")),
      by = names(intervalos_actividad)]
  } else {
    # Para devolver solo el dia objetivo basta retener las fechas que pueden
    # aportar observaciones a los arrastres de estado, atributos o levantes.
    ids_activos <- intervalos_actividad[fecha_inicio_activo <= dia_prediccion &
        fecha_fin_activo >= dia_prediccion, unique(levante_contenedor_id)]
    if (!length(ids_activos)) return(data.table::data.table())
    intervalos <- intervalos_actividad[levante_contenedor_id %in% ids_activos]
    fechas <- unique(data.table::rbindlist(list(
      eventos_estado[levante_contenedor_id %in% ids_activos, .(levante_contenedor_id, dia = dia_fact)],
      datos[levante_contenedor_id %in% ids_activos & !is.na(dia_levante),
        .(levante_contenedor_id, dia = dia_levante)],
      data.table::data.table(levante_contenedor_id = ids_activos, dia = dia_prediccion)
    )))
    fechas[, fin := dia]
    data.table::setkey(intervalos, levante_contenedor_id, fecha_inicio_activo, fecha_fin_activo)
    coincidencias <- data.table::foverlaps(fechas, intervalos,
      by.x = c("levante_contenedor_id", "dia", "fin"), type = "within", which = TRUE, nomatch = NULL)
    grilla <- intervalos[coincidencias$yid]
    grilla[, dia := fechas$dia[coincidencias$xid]]
  }

  cols_atributos <- c("levante_periodo", "levante_longitud", "levante_latitud", "levante_circuito",
    "levante_posicion_en_circuito", "levante_motivo_no_levante_id", "levante_motivo_no_levante_descripcion")

  data.table::setorder(eventos_estado, levante_contenedor_id, dia_fact, fecha_fact, fecha_levante)
  estado_dia <- eventos_estado[, .SD[.N], by = .(levante_contenedor_id, dia_fact), .SDcols = c("fecha_fact",
    "levante_activo", cols_atributos)]
  data.table::setnames(estado_dia, "dia_fact", "dia")
  estado_dia[, `:=`(estado_activo_obs = levante_activo, contenedor_observado_estado_dia = TRUE)]
  estado_dia[, levante_activo := NULL]

  levantes <- data.table::copy(datos[!is.na(fecha_levante)])
  if (nrow(levantes) > 0L) {
    data.table::setorder(levantes, levante_contenedor_id, fecha_levante, fecha_fact)

    levantes[, `:=`(id_ant = data.table::shift(levante_contenedor_id), fecha_levante_ant = data.table::shift(fecha_levante))]

    levantes[, tiempo_desde_ant := data.table::fifelse(levante_contenedor_id == id_ant,
      as.numeric(difftime(fecha_levante, fecha_levante_ant, units = "days")), NA_real_)]

    levantes_dia <- levantes[order(-tiempo_desde_ant)][, .SD[1], by = .(levante_contenedor_id,
      dia_levante)]

    levantes_dia <- levantes_dia[, .(levante_contenedor_id, dia = dia_levante, fecha_levante,
      fecha_fact_levante = fecha_fact, tiempo_desde_ant, contenedor_observado_levante_dia = TRUE)]
  } else {
    levantes_dia <- data.table::data.table(levante_contenedor_id = character(), dia = data.table::as.IDate(character()),
      fecha_levante = as.POSIXct(character()), fecha_fact_levante = as.POSIXct(character()),
      tiempo_desde_ant = numeric(), contenedor_observado_levante_dia = logical())
  }

  datos <- estado_dia[grilla, on = .(levante_contenedor_id, dia)]
  datos <- levantes_dia[datos, on = .(levante_contenedor_id, dia)]

  data.table::setorder(datos, levante_contenedor_id, intervalo_actividad_id, dia)

  datos[is.na(contenedor_observado_estado_dia), contenedor_observado_estado_dia := FALSE]
  datos[is.na(contenedor_observado_levante_dia), contenedor_observado_levante_dia :=
    FALSE]
  datos[, contenedor_observado_dia := contenedor_observado_estado_dia]

  datos[contenedor_observado_estado_dia == TRUE, fecha_ultima_observacion_estado :=
    dia]
  datos[contenedor_observado_estado_dia == TRUE, fecha_siguiente_observacion_estado :=
    dia]
  datos[, fecha_ultima_observacion_estado := zoo::na.locf(fecha_ultima_observacion_estado,
    na.rm = FALSE), by = .(levante_contenedor_id, intervalo_actividad_id)]
  datos[, fecha_siguiente_observacion_estado := zoo::na.locf(fecha_siguiente_observacion_estado,
    na.rm = FALSE, fromLast = TRUE), by = levante_contenedor_id]
  datos[, dias_desde_ultima_observacion_estado := as.numeric(dia - fecha_ultima_observacion_estado)]
  datos[, dias_hasta_siguiente_observacion_estado := as.numeric(fecha_siguiente_observacion_estado -
    dia)]
  datos[, actividad_observada_o_inferida := data.table::fifelse(contenedor_observado_estado_dia,
    "observada", "inferida")]
  datos[, dias_total_tramo_inferido_estado := data.table::fifelse(actividad_observada_o_inferida ==
    "observada", 0, data.table::fifelse(!is.na(fecha_siguiente_observacion_estado), pmax(as.numeric(fecha_siguiente_observacion_estado -
    fecha_ultima_observacion_estado) - 1, 0), as.numeric(fecha_fin_activo - fecha_ultima_observacion_estado)))]
  datos[, actividad_inferida_lejana := actividad_observada_o_inferida == "inferida" &
    !is.na(dias_desde_ultima_observacion_estado) & dias_desde_ultima_observacion_estado >
    umbral_inferencia_lejana_dias]

  datos[, (cols_atributos) := lapply(.SD, zoo::na.locf, na.rm = FALSE), by = levante_contenedor_id,
    .SDcols = cols_atributos]

  datos[, (cols_atributos) := lapply(.SD, zoo::na.locf, na.rm = FALSE, fromLast = TRUE),
    by = levante_contenedor_id, .SDcols = cols_atributos]

  datos[, estado_activo_prop := zoo::na.locf(estado_activo_obs, na.rm = FALSE), by = .(levante_contenedor_id,
    intervalo_actividad_id)]

  datos[is.na(estado_activo_prop), estado_activo_prop := 1L]
  datos[, contenedor_activo_dia := estado_activo_prop == 1L]
  datos[, contenedor_dia_elegible_modelo := contenedor_activo_dia == TRUE & (actividad_observada_o_inferida ==
    "observada" | (actividad_observada_o_inferida == "inferida" & !is.na(dias_desde_ultima_observacion_estado) &
    !is.na(dias_total_tramo_inferido_estado) & dias_desde_ultima_observacion_estado <=
    umbral_inferencia_lejana_dias & dias_total_tramo_inferido_estado <= max_dias_total_tramo_inferido_elegible))]

  datos[, fecha_ultimo_levante := zoo::na.locf(fecha_levante, na.rm = FALSE), by = .(levante_contenedor_id,
    intervalo_actividad_id)]

  datos[, horas_desde_ultimo_levante := as.numeric(difftime(as.POSIXct(dia) + lubridate::hours(24),
    fecha_ultimo_levante, units = "hours"))]

  datos[, `:=`(x = as.numeric(levante_longitud), y = as.numeric(levante_latitud))]

  datos[, tiempo_desde_ant_aj := horas_desde_ultimo_levante/24]
  datos[, tiempo_desde_ant_aj_v2 := data.table::fifelse(contenedor_activo_dia, tiempo_desde_ant_aj,
    NA_real_)]

  # Correccion R04 aprobada: anclar el corte al reloj local, no a medianoche UTC.
  datos[, fecha_corte_prediccion := as.POSIXct(paste(as.character(dia), "00:00:00"),
    tz = zona_horaria) + lubridate::hours(hora_corte_prediccion)]

  if (nrow(levantes) > 0L) {
    levantes_pred <- unique(levantes[!is.na(fecha_levante), .(levante_contenedor_id,
      fecha_ultimo_levante_pred = fecha_levante)])
    levantes_pred[, fecha_corte_prediccion := fecha_ultimo_levante_pred]

    datos[, fila_pred := .I]
    consulta_pred <- datos[, .(fila_pred, levante_contenedor_id, fecha_corte_prediccion)]

    data.table::setkey(levantes_pred, levante_contenedor_id, fecha_corte_prediccion)
    data.table::setkey(consulta_pred, levante_contenedor_id, fecha_corte_prediccion)

    ultimo_pred <- levantes_pred[consulta_pred, roll = Inf][, .(fila_pred, fecha_ultimo_levante_pred)]

    datos[ultimo_pred, fecha_ultimo_levante_pred := i.fecha_ultimo_levante_pred, on = "fila_pred"]
    datos[, fila_pred := NULL]

    datos[!is.na(fecha_ultimo_levante_pred) & fecha_ultimo_levante_pred < as.POSIXct(fecha_inicio_activo),
      fecha_ultimo_levante_pred := as.POSIXct(NA)]
  } else {
    datos[, fecha_ultimo_levante_pred := as.POSIXct(NA)]
  }

  datos[, horas_desde_ultimo_levante_pred := as.numeric(difftime(fecha_corte_prediccion,
    fecha_ultimo_levante_pred, units = "hours"))]
  datos[, tiempo_desde_ultimo_levante_pred := horas_desde_ultimo_levante_pred/24]
  datos[, tiempo_desde_ultimo_levante_pred_v2 := data.table::fifelse(contenedor_activo_dia,
    tiempo_desde_ultimo_levante_pred, NA_real_)]

  datos[, anio := as.integer(format(dia, "%Y"))]
  datos[, anio_mes := as.integer(format(dia, "%Y%m"))]

  if (!is.null(anio_mes_objetivo)) {
    datos <- datos[anio_mes %in% anio_mes_objetivo]
  }

  if (!is.null(dia_prediccion)) {
    datos <- datos[dia == dia_prediccion]
  }
  datos[]
}
