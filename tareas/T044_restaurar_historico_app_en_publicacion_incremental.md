# T044 - Restaurar Historico App En Publicacion Incremental

Estado: en proceso
Prioridad: alta
Area: app / publicacion / historico / S3
Fecha de creacion: 2026-12-16
Relacionadas: T038, T039, T042 y T043.

## Contexto

Despues de completar la migracion y activar
`app_20261214_36f1043ec53c`, la app muestra correctamente el corte operativo,
pero no ofrece dias historicos y la pestana Evaluacion temporal informa:

`No hay serie de evaluacion disponible. Revise APP_HISTORICO_PATH.`

La app debe seguir siendo solo lectora. La reparacion pertenece al proceso de
publicacion externo y no debe recalcular dentro de Shiny.

## Diagnostico Estatico Confirmado

1. `APP_HISTORICO_PATH` no participa en el lector actual. El texto del mensaje
   es legacy y resulta enganoso. `resolver_path_serie_app()` siempre resuelve
   `historico/serie_historica_com` dentro de la publicacion activa.
2. `rf_app_context()` materializa desde el manifiesto compartido todos los
   archivos salvo el detalle cluster-dia. Por tanto, si la serie estuviera en
   el manifiesto activo, su directorio quedaria disponible para la app.
3. `rf_build_active_app_publication()` construye `scores` y `series` solamente
   con el dia activo recibido. Luego `rf_build_app_products()` crea una
   publicacion nueva con ese unico dia. No incorpora la publicacion anterior.
4. `rf_publish_shared_app_version()` deduplica objetos por SHA-256, pero no
   fusiona inventarios ni historicos entre versiones. El manifiesto nuevo solo
   referencia los archivos presentes en su fuente.
5. La fila agregada del dia operativo suele quedar con
   `estado_observacion = pendiente_validacion`. `cargar_serie_evolucion()`
   conserva exclusivamente filas `cerrado`; una publicacion de un solo dia
   pendiente produce una serie vacia y dispara el mensaje observado.
6. Ya existe la funcion correcta para preservar una semilla:
   `rf_extend_app_publication()`. Sin embargo, el camino diario de
   `rf_pipeline_publish_app()` llama a `rf_build_active_app_publication()` y
   nunca usa esa extension.
7. Las pruebas cubren por separado la publicacion diaria, el almacen de objetos
   compartidos y la extension historica. Falta una regresion integral que cree
   una segunda publicacion y exija conservar dias, serie y detalle de la
   primera.
8. `rf_pipeline_publication_matches()` considera idempotente una publicacion si
   coincide su procedencia. No comprueba `history_days`, continuidad de fechas
   ni presencia de una serie cerrada; por eso una publicacion sin historico
   puede quedar aceptada como `sin_cambios`.
9. `reconstruir_historico_app.R` no es seguro para ejecutar sin cambios sobre
   el almacen actual: todavia usa `rf_publish_version()` y
   `rf_activate_version()`, correspondientes al contrato legacy. La app activa
   usa manifiestos compartidos y debe publicarse/activarse con
   `rf_publish_shared_app_version()` y `rf_activate_shared_app_version()`.

## Hipotesis Sobre El Estado S3

La causa mas probable es que las publicaciones creadas el 2026-10-31,
2026-11-30 y 2026-12-14 contengan solo su respectivo dia. Debe confirmarse
manana leyendo unicamente los manifiestos S3 y contando:

- `history_days` por familia;
- rutas con rol `series`;
- meses de `historico/serie_historica_com`;
- `dates` dentro de `publicacion.rds`.

No descargar Parquet ni ejecutar reconstrucciones para este diagnostico.

## Plan Propuesto

1. Confirmar por metadatos el inventario de la version activa y de
   `app_observados_20261006_5fb7f03614ea`, que puede servir como semilla
   historica convertida.
2. Agregar una prueba de dos publicaciones consecutivas que falle si la
   segunda pierde fechas o series previas.
3. Adaptar primero `reconstruir_historico_app.R` al contrato compartido actual;
   no usar su activacion legacy contra el prefijo S3 vigente.
4. Separar explicitamente dos caminos:
   - actualizacion diaria: extender la publicacion activa con un bloque
     contiguo mediante `rf_extend_app_publication()`;
   - puesta al dia excepcional: reconstruir desde la semilla validada hasta el
     corte requerido fuera de Shiny.
5. Publicar una version reparada nueva sin reemplazar objetos existentes y sin
   borrar las versiones actuales.
6. Validar antes de activar: continuidad de fechas, inventario, objetos S3,
   serie cerrada no vacia, detalle COM/ZL y lectura de la app.
7. Activar al final y conservar rollback a
   `app_20261214_36f1043ec53c`.
8. Reemplazar el mensaje legacy de `APP_HISTORICO_PATH` por uno que mencione la
   ausencia de serie en la publicacion activa.

## Criterio De Finalizacion

- La publicacion activa conserva el historico validado previo y agrega el nuevo
  bloque sin duplicar objetos fisicos.
- Evaluacion temporal carga una serie cerrada no vacia.
- Los selectores historicos muestran todos los dias esperados para COM y ZL.
- Una segunda actualizacion diaria conserva nuevamente el historico.
- Idempotencia, rollback y restauracion quedan probados en S3.
- Shiny continua siendo solo lectora y no calcula features ni scores.

## Restricciones Para Retomar

- No borrar ni sobrescribir las publicaciones actuales.
- No ejecutar `reconstruir_historico_app.R` hasta confirmar la semilla y el
  rango por metadatos y adaptarlo al contrato compartido.
- No asumir que `APP_HISTORICO_PATH` resuelve el problema: la variable no se
  usa en el lector vigente.
- Evitar descargas masivas; inspeccionar primero manifiestos JSON y
  `publicacion.rds` pequeno.
