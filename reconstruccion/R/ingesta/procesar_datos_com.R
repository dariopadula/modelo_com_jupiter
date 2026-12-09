# Valida marcas declaradas sin inferir cierre a partir del ultimo evento.  Entrada:
# lista de marcas de fuente. Salida: TRUE invisible o error.
rf_source_marks <- function(marks) {
  required <- c("source_id", "timezone", "complete_through", "available_through_timestamp")
  if (!is.list(marks) || !all(required %in% names(marks))) {
    stop("Faltan marcas explicitas de la fuente")
  }
  if (!identical(marks$timezone, "America/Montevideo")) {
    stop("Zona horaria de fuente incompatible")
  }
  if (!is.character(marks$source_id) || length(marks$source_id) != 1L || !nzchar(marks$source_id)) {
    stop("Fuente sin identificador")
  }
  closed <- marks$complete_through
  if (!is.null(closed) && (!inherits(closed, "Date") || length(closed) != 1L || is.na(closed))) {
    stop("Cierre debe ser Date o NULL cuando no esta declarado")
  }
  available <- marks$available_through_timestamp
  if (!is.null(available) && (!inherits(available, "POSIXct") || length(available) != 1L ||
    is.na(available))) {
    stop("Disponibilidad debe ser POSIXct o NULL")
  }
  invisible(TRUE)
}

# Construye asignaciones, base y features desde tablas historicas preparadas.  Entrada:
# fuentes y mapa propios en memoria. Salida: derivados y marcas sin inferir frescura.
rf_process_prepared_com <- function(inputs) {
  required <- c("levante", "com", "position_map", "marks", "from", "through", "target_clusters")
  if (!all(required %in% names(inputs)))
    stop("Insumos COM incompletos")
  rf_source_marks(inputs$marks)
  if (!inherits(inputs$from, "Date") || !inherits(inputs$through, "Date") || length(inputs$from) !=
    1L || length(inputs$through) != 1L || anyNA(c(inputs$from, inputs$through)) || inputs$from >
    inputs$through) {
    stop("Rango de procesamiento invalido")
  }
  levante <- data.table::copy(data.table::as.data.table(inputs$levante))
  com <- data.table::copy(data.table::as.data.table(inputs$com))
  map <- data.table::copy(data.table::as.data.table(inputs$position_map))
  versions <- unique(map$version_cluster)
  if (length(versions) != 1L || anyNA(versions))
    stop("Mapa debe tener una sola version espacial")
  levante <- levante[dia >= inputs$from & dia <= inputs$through]
  com <- com[dia >= inputs$from & dia <= inputs$through]
  if (!nrow(levante))
    stop("No hay levantes en el rango")
  assignments <- asignar_com_a_contenedores_activos(com, levante, map)$asignaciones_com
  # El rango viene del insumo declarado, no del primer/ultimo reclamo: conserva dias
  # sin eventos.
  base <- construir_base_cluster_dia(levante, assignments, map, limitar_rango_fechas_com = FALSE)$base_cluster_dia
  base <- base[cluster_id %in% inputs$target_clusters]
  if (!nrow(base))
    stop("Sin clusters objetivo en la base")
  rezago_com <- if (isTRUE(inputs$pilot_prediction_day)) 2L else 1L
  features <- construir_features_historicas_cluster_dia(base,
    rezago_reclamos_dias = rezago_com)$features_cluster_dia
  # Diferenciar cero cerrado de un dia cuyo cierre no esta declarado.
  controls <- data.table::data.table(dia = seq(inputs$from, inputs$through, by = "day"))
  counts <- com[, .(eventos_del_bloque = .N), by = dia]
  controls <- counts[controls, on = "dia"]
  controls[is.na(eventos_del_bloque), eventos_del_bloque := 0L]
  controls[, estado_fuente := "no_cerrado"]
  if (!is.null(inputs$marks$complete_through)) {
    controls[dia <= inputs$marks$complete_through, estado_fuente := ifelse(eventos_del_bloque ==
      0L, "sin_eventos", "cerrado_con_eventos")]
  }
  list(assignments = assignments, base = base, features = features, marks = inputs$marks,
    controls = controls, version_cluster = versions[[1L]], cutoff_policy = "historico_preparado_corte_heredado_no_recalculado",
    closure_status = if (is.null(inputs$marks$complete_through)) "no_declarado" else "declarado")
}

# Prepara fuentes crudas con corte local corregido y asignacion espacial propia.
# Entrada: fuentes, referencia, rango, marcas y medicion opcional. Salida: derivados COM.
rf_process_raw_com <- function(inputs, medir = function(etapa, expresion) force(expresion)) {
  required <- c("raw_com", "raw_levante", "cluster_members_ref", "marks", "from", "through",
    "target_clusters")
  if (!all(required %in% names(inputs)))
    stop("Insumos crudos incompletos")
  rf_source_marks(inputs$marks)
  old_timezone <- Sys.getenv("TZ", unset = NA_character_)
  Sys.setenv(TZ = "America/Montevideo")
  on.exit({
    if (is.na(old_timezone)) Sys.unsetenv("TZ") else Sys.setenv(TZ = old_timezone)
  }, add = TRUE)
  levante <- medir("levantes_observados", preparar_datos_levante(
    data.table::copy(inputs$raw_levante), fecha_min = inputs$from, fecha_max = inputs$through))
  zl_events <- medir("preparacion_observados_zl",
    rf_prepare_zl_observation_events(data.table::copy(inputs$raw_com)))
  com <- medir("preparacion_com", preparar_datos_com(data.table::copy(inputs$raw_com)))
  if (isTRUE(inputs$daily_cutoffs)) {
    # Las etiquetas COM usan la actividad observada. Las variables predictivas
    # usan unicamente el estado y los levantes conocidos al corte de cada dia.
    dias <- seq(inputs$from, inputs$through, by = "day")
    eventos <- medir("normalizacion_levantes", rf_normalizar_levantes(
      data.table::copy(inputs$raw_levante), "America/Montevideo", "America/Montevideo"))
    contexto_dias <- if (is.null(inputs$levante_context_days)) 90L else inputs$levante_context_days
    bloque_levantes <- medir("levantes_bloque", preparar_datos_levante_bloque(eventos, dias,
      contexto_dias = contexto_dias, usar_estado_previo = !isFALSE(inputs$use_levante_context),
      datos_normalizados = TRUE))
    operativos <- bloque_levantes$datos
    referencia <- data.table::copy(inputs$cluster_members_ref)
    mapa_observado <- medir("mapa_observado",
      asignar_posiciones_levante_a_clusters(levante, referencia)$contenedor_posicion_cluster_actual)
    mapa_operativo <- medir("mapa_operativo",
      asignar_posiciones_levante_a_clusters(operativos, referencia)$contenedor_posicion_cluster_actual)
    com[, dia := data.table::as.IDate(fecha_de_reclamo, tz = "America/Montevideo")]
    com <- com[dia >= inputs$from & dia <= inputs$through]
    asignaciones <- medir("asignacion_com",
      asignar_com_a_contenedores_activos(com, levante, mapa_observado)$asignaciones_com)
    if (nrow(zl_events)) {
      zl_events <- zl_events[
        dia >= inputs$from & dia <= inputs$through
      ]
      if (is.null(inputs$marks$complete_through)) {
        zl_events <- zl_events[0L]
      } else {
        zl_events <- zl_events[
          dia <= data.table::as.IDate(inputs$marks$complete_through)
        ]
      }
    }
    observations_zl <- medir("observados_zl",
      rf_build_zl_observations(zl_events, levante, mapa_observado,
        unique(referencia$version_cluster), inputs$target_clusters))
    base <- medir("base_cluster_dia", construir_base_cluster_dia(
      operativos, asignaciones, mapa_operativo, limitar_rango_fechas_com = FALSE)$base_cluster_dia)
    base <- base[cluster_id %in% inputs$target_clusters]
    if (!setequal(unique(as.integer(base$dia)), as.integer(dias))) {
      stop("La base inicial no cubre todos los dias solicitados")
    }
    features <- medir("features_historicas", construir_features_historicas_cluster_dia(
      base, rezago_reclamos_dias = 2L)$features_cluster_dia)
    return(list(assignments = asignaciones, base = base, features = features,
      observations_zl = observations_zl,
      marks = inputs$marks, version_cluster = unique(referencia$version_cluster),
      cutoff_policy = "01:00_America/Montevideo_y_COM_D-2",
      closure_status = if (is.null(inputs$marks$complete_through)) "no_declarado" else "declarado",
      processed_through = inputs$through,
      levante_context = bloque_levantes$contexto[c("filas_entrada", "filas_contexto",
        "memoria_entrada_bytes", "memoria_contexto_bytes", "corte_inicial", "corte_final",
        "contexto_dias")]))
  }
  if (isTRUE(inputs$pilot_prediction_day)) {
    dia_objetivo <- data.table::as.IDate(inputs$through)
    operativos <- preparar_datos_levante(data.table::copy(inputs$raw_levante),
      fecha_min = inputs$from, dia_prediccion = dia_objetivo)
    if (!nrow(operativos)) stop("Sin levantes disponibles al corte del dia piloto")
    levante <- data.table::rbindlist(list(levante[dia < dia_objetivo], operativos),
      use.names = TRUE)
    com <- com[dia <= dia_objetivo - 2L]
  }
  map <- asignar_posiciones_levante_a_clusters(levante, data.table::copy(inputs$cluster_members_ref))$contenedor_posicion_cluster_actual
  prepared <- list(levante = levante, com = com, position_map = map, marks = inputs$marks,
    from = inputs$from, through = inputs$through, target_clusters = inputs$target_clusters,
    pilot_prediction_day = inputs$pilot_prediction_day)
  result <- rf_process_prepared_com(prepared)
  if (nrow(zl_events)) {
    zl_events <- zl_events[
      dia >= inputs$from & dia <= inputs$through
    ]
    if (is.null(inputs$marks$complete_through)) {
      zl_events <- zl_events[0L]
    } else {
      zl_events <- zl_events[
        dia <= data.table::as.IDate(inputs$marks$complete_through)
      ]
    }
  }
  result$observations_zl <- medir("observados_zl",
    rf_build_zl_observations(zl_events, levante, map,
      unique(map$version_cluster), inputs$target_clusters))
  if (isTRUE(inputs$pilot_prediction_day)) {
    result$pilot_prediction_day <- as.Date(inputs$through)
    result$features_dia <- result$features[dia == dia_objetivo]
    if (!nrow(result$features_dia)) stop("Sin features para el dia piloto")
  }
  result$cutoff_policy <- "01:00_America/Montevideo_R04"
  result
}

# Continua un historico confirmado con un bloque crudo contiguo. Las filas
# previas se anexan sin recalcular ni reemplazar.
rf_process_raw_com_incremental <- function(previous, inputs,
  medir = function(etapa, expresion) force(expresion)) {
  required <- c("assignments", "base", "features", "processed_through",
    "cutoff_policy", "version_cluster")
  if (!is.list(previous) || !all(required %in% names(previous))) {
    stop("Historico previo incompleto para continuar")
  }
  if (!identical(previous$cutoff_policy,
      "01:00_America/Montevideo_y_COM_D-2")) {
    stop("Politica de corte previa incompatible")
  }
  expected_from <- as.Date(previous$processed_through) + 1L
  if (!identical(as.Date(inputs$from), expected_from)) {
    stop("El incremento debe comenzar el dia posterior al historico")
  }
  if (!isTRUE(inputs$daily_cutoffs)) {
    stop("El incremento requiere cortes diarios declarados")
  }

  block <- rf_process_raw_com(inputs, medir = medir)
  previous_version <- unique(as.character(previous$version_cluster))
  block_version <- unique(as.character(block$version_cluster))
  if (length(previous_version) != 1L || length(block_version) != 1L ||
      !identical(previous_version, block_version)) {
    stop("La referencia espacial cambio durante el incremento")
  }
  features_new <- medir("features_incrementales",
    construir_features_historicas_incrementales(previous$base, block$base,
      rezago_reclamos_dias = 2L))
  if (!identical(names(previous$features), names(features_new))) {
    stop("El esquema de features incrementales cambio")
  }

  assignments_previous <- data.table::copy(data.table::as.data.table(previous$assignments))
  base_previous <- data.table::copy(data.table::as.data.table(previous$base))
  features_previous <- data.table::copy(data.table::as.data.table(previous$features))
  observations_previous <- if ("observations_zl" %in% names(previous)) {
    data.table::copy(data.table::as.data.table(previous$observations_zl))
  } else {
    rf_empty_zl_observations()
  }
  # Arrow recupera fechas como Date, mientras que los bloques nuevos usan
  # IDate. Normalizar antes de anexar evita que rbindlist rechace clases
  # temporalmente equivalentes.
  for (table in list(assignments_previous, base_previous, features_previous,
      observations_previous)) {
    if ("dia" %in% names(table)) table[, dia := data.table::as.IDate(dia)]
  }
  assignments_block <- data.table::copy(data.table::as.data.table(block$assignments))
  if ("dia" %in% names(assignments_block)) {
    assignments_block[, dia := data.table::as.IDate(dia)]
  }
  block$base <- data.table::copy(data.table::as.data.table(block$base))
  block$base[, dia := data.table::as.IDate(dia)]
  features_new <- data.table::copy(data.table::as.data.table(features_new))
  features_new[, dia := data.table::as.IDate(dia)]
  block$observations_zl <- data.table::copy(
    data.table::as.data.table(block$observations_zl))
  block$observations_zl[, dia := data.table::as.IDate(dia)]
  if (!nrow(assignments_block)) {
    assignments_block <- assignments_previous[0L]
  } else if (!identical(names(assignments_previous), names(assignments_block))) {
    stop("El esquema de asignaciones incrementales cambio")
  }
  assignments <- data.table::rbindlist(list(assignments_previous, assignments_block),
    use.names = TRUE, fill = FALSE)
  base <- data.table::rbindlist(list(base_previous, block$base),
    use.names = TRUE, fill = FALSE)
  features <- data.table::rbindlist(list(features_previous, features_new),
    use.names = TRUE, fill = FALSE)
  observations_zl <- data.table::rbindlist(list(
    observations_previous, block$observations_zl
  ), use.names = TRUE, fill = FALSE)
  if (anyDuplicated(assignments, by = c("dia", "id")) ||
      anyDuplicated(base, by = c("dia", "cluster_id")) ||
      anyDuplicated(features, by = c("dia", "cluster_id")) ||
      anyDuplicated(observations_zl, by = c("dia", "cluster_id"))) {
    stop("El incremento genero claves duplicadas")
  }

  list(assignments = assignments, base = base, features = features,
    observations_zl = observations_zl,
    marks = block$marks, version_cluster = block$version_cluster,
    cutoff_policy = block$cutoff_policy, closure_status = block$closure_status,
    processed_through = block$processed_through,
    previous_processed_through = as.Date(previous$processed_through),
    incremental_from = as.Date(inputs$from), levante_context = block$levante_context)
}

# Procesa solo el bloque nuevo usando un checkpoint compacto de features.
rf_process_raw_com_incremental_state <- function(checkpoint, inputs,
  medir = function(etapa, expresion) force(expresion)) {
  required <- c("processed_through", "cutoff_policy", "version_cluster",
    "feature_state")
  if (!is.list(checkpoint) || !all(required %in% names(checkpoint))) {
    stop("Checkpoint previo incompleto")
  }
  if (!identical(checkpoint$cutoff_policy,
      "01:00_America/Montevideo_y_COM_D-2") ||
      !identical(as.Date(inputs$from), as.Date(checkpoint$processed_through) + 1L)) {
    stop("Checkpoint incompatible con el incremento")
  }
  block <- rf_process_raw_com(inputs, medir = medir)
  if (!identical(unique(as.character(checkpoint$version_cluster)),
      unique(as.character(block$version_cluster)))) {
    stop("La referencia espacial cambio durante el incremento")
  }
  features_new <- medir("features_incrementales",
    construir_features_historicas_incrementales(
      checkpoint$feature_state$base_contexto, block$base,
      rezago_reclamos_dias = 2L, estado_previo = checkpoint$feature_state))
  feature_state <- construir_estado_features_incrementales(block$base,
    block$processed_through, estado_previo = checkpoint$feature_state)
  list(assignments = block$assignments, base = block$base,
    features = features_new, marks = block$marks,
    observations_zl = block$observations_zl,
    version_cluster = block$version_cluster,
    cutoff_policy = block$cutoff_policy,
    closure_status = block$closure_status,
    processed_through = block$processed_through,
    previous_processed_through = as.Date(checkpoint$processed_through),
    incremental_from = as.Date(inputs$from),
    levante_context = block$levante_context, feature_state = feature_state)
}
