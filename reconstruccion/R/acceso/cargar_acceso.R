# Carga exclusivamente los componentes propios de acceso y publicacion R09.
rf_load_access <- function(root, envir = parent.frame()) {
  files <- c("acceso/configuracion.R", "acceso/almacen.R", "publicacion/versiones.R",
    "publicacion/objetos_compartidos_app.R",
    "acceso/entregas.R", "acceso/archivo_crudos.R", "acceso/reconciliar_crudos.R",
    "acceso/bootstrap_crudos.R", "acceso/derivados_parquet.R",
    "acceso/derivados_versionados.R", "acceso/observados_zl_versionados.R",
    "acceso/impala.R", "acceso/lector_app.R")
  for (file in files) source(file.path(root, "R", file), local = envir, encoding = "UTF-8")
  invisible(files)
}
