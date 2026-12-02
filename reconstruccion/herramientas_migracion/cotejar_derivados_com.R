# Compara exactamente asignaciones, base y features de dos derivados COM.

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) {
  stop("Uso: cotejar_derivados_com.R <referencia.rds> <nuevo.rds>")
}
if (!all(file.exists(args))) stop("Falta uno de los RDS a comparar")

reference <- readRDS(args[[1L]])
candidate <- readRDS(args[[2L]])
tables <- c("assignments", "base", "features")
for (table in tables) {
  if (!identical(reference[[table]], candidate[[table]])) {
    stop("Diferencia exacta en ", table)
  }
}

context <- candidate$levante_context
required <- c("filas_entrada", "filas_contexto", "memoria_entrada_bytes",
  "memoria_contexto_bytes")
if (!is.list(context) || !all(required %in% names(context))) {
  stop("La salida nueva no informa el contexto de levantes")
}

cat(sprintf("R10_COTEJO_REAL_OK filas=%d/%d memoria_mb=%.1f/%.1f\n",
  context$filas_contexto, context$filas_entrada,
  context$memoria_contexto_bytes / 1024^2, context$memoria_entrada_bytes / 1024^2))
