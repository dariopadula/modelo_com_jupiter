# Prepara una entrega incremental fuentes_v2 desde dos snapshots Parquet.

arguments <- commandArgs(trailingOnly = FALSE)
script <- sub("^--file=", "", grep("^--file=", arguments, value = TRUE)[[1L]])
root <- normalizePath(file.path(dirname(script), ".."), winslash = "/", mustWork = TRUE)
source(file.path(root, "R/configuracion/runtime_r07.R"))
rf_init_r07()
source(file.path(root, "R/acceso/cargar_acceso.R"))
rf_load_access(root)

args <- commandArgs(trailingOnly = TRUE)
if (!length(args) %in% 6:7) {
  stop(paste("Uso: preparar_entrega_snapshot.R <com_snapshot> <levante_snapshot>",
    "<salida_nueva> <delivery_id> <primer_mes_YYYYMM> <complete_through_YYYY-MM-DD>",
    "[context_days]"))
}
context_days <- if (length(args) == 7L) as.integer(args[[7L]]) else 90L
if (length(context_days) != 1L || is.na(context_days) || context_days < 0L) {
  stop("context_days debe ser un entero no negativo")
}

result <- rf_prepare_snapshot_delivery(args[[1L]], args[[2L]], args[[3L]],
  args[[4L]], args[[5L]], args[[6L]], context_days = context_days)

cat("T2_ENTREGA_SNAPSHOT_OK: delivery=", result$delivery_id,
  " meses_objetivo=", paste(result$target_months, collapse = ","),
  " meses_contexto=", length(result$context_months),
  " context_days=", context_days,
  " filas_com=", result$rows[["com"]],
  " filas_levante=", result$rows[["levante"]], "\n", sep = "")
