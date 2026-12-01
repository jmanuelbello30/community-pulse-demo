# Frontend de Community Pulse

Aplicación Angular (sin SSR) que consume la API de Rails por `POST /graphql`. El portal residente permite buscar, publicar, apoyar y denunciar reclamos, revisar coincidencias y consultar resoluciones. El portal administrativo incluye **Resumen** para consultar las cifras del período, **Gestión de reclamos** para revisar el historial y moderar publicaciones y denuncias, y **Asamblea** para consultar e imprimir el reporte. Ambos portales comparten el inicio, la restauración y el cierre de sesión.

## Trabajar con OpenCode

Inicia `opencode` desde la raíz del repositorio en WSL, no desde `frontend/`, y sigue el flujo de trabajo de [`AGENTS.md`](../AGENTS.md). Para cambios en el frontend, usa la skill [`angular-frontend`](../.opencode/skills/angular-frontend/SKILL.md).

## Requisitos

- Node 24 de Linux. `frontend/mise.toml` lo fija para esta carpeta: `mise install` dentro de `frontend/`. Comprueba que `node` y `npm` salgan de Linux (`which node`), no de `/mnt/c`.
- Angular 22 y TypeScript 6.0.x, fijados por `package-lock.json`. Compatibilidad según `angular.dev/reference/versions`.
- Rails en `http://localhost:3000` con la base de desarrollo y los seeds cargados (ver la [guía de arranque](../README.md#2-cómo-levantarlo-localmente)).

## Uso

```bash
cd frontend
npm ci                # instala según package-lock.json
npm start
```

Abre `http://localhost:4200`. En desarrollo el navegador habla solo con Angular; el [proxy](proxy.conf.json) reenvía `/graphql` a Rails, por lo que no hace falta CORS. El despliegue de producción queda fuera de esta entrega.

Para comprobar el proyecto, ejecuta desde `frontend/` en otra terminal o después de detener `npm start`:

```bash
npm run typecheck     # tipos y plantillas estrictas (ngc)
npm run test:ci       # pruebas sin watch (Vitest, el runner que genera el CLI)
npm run build         # build de producción en dist/
```

## Estructura

- `src/app/core/graphql`: cliente único, decodificación en el borde de red, errores e interceptor.
- `src/app/core/auth`: sesión (estados, época, restauración, logout) y guards.
- `src/app/core/period`: períodos como días de calendario de America/Santiago, sin desplazamientos por UTC.
- `src/app/layout`: layout administrativo (sidebar fijo en escritorio, drawer en móvil).
- `src/app/features`: `login`, `session-screens`, `resident-complaints`, `summary`, `complaint-detail`, `complaint-management` y `assembly`.
- `src/app/shared`: componentes visuales y modelos compartidos.
- `src/styles`: tokens (Civic Emerald) y base.

## Sesión

- El token vive en `sessionStorage` (por pestaña); la contraseña nunca se guarda. Al abrir, se restaura con `me`.
- Solo un logout explícito o `UNAUTHENTICATED` terminan la sesión; un error de red conserva el token y ofrece reintentar.
- Cada sesión tiene una época: las respuestas de una sesión anterior se descartan y no pueden cerrar ni restaurar otra.
- Los guards solo organizan la navegación; Rails sigue autorizando. Al iniciar o restaurar la sesión, `/` dirige a `/resumen` para administración o a `/residente/reclamos` para residentes. Las URLs directas también comprueban el rol.
- Si `signOut` falla, los datos locales se borran igualmente y el login avisa que no se pudo confirmar el cierre en el servidor.

## Reclamos del residente (`/residente/reclamos`)

- Listado visible de la comunidad, con búsqueda en título y descripción, filtros de categoría y estado, y paginación numerada. El salto directo usa `page` en GraphQL; los enlaces anteriores con `after` o `before` siguen funcionando. La URL conserva los criterios y la posición al volver del detalle o recargar; cambiar o limpiar un criterio vuelve a la primera página. El total de páginas y el rango usan el total filtrado del servidor.
- «Limpiar filtros» aparece si hay criterios aplicados, también cuando no hay coincidencias. Borra la búsqueda, la categoría, el estado y el cursor, vuelve a la primera página y deja el foco en el buscador.
- El listado, los similares y el detalle muestran «Tu reclamo» sin acción de apoyo cuando Rails indica `viewerIsAuthor`, incluso en publicaciones anónimas. Si Rails responde `OWN_COMPLAINT` a un intento de apoyo, se actualiza la indicación sin reintentar. Las tarjetas de otros residentes conservan «Ya apoyaste» o «Sin apoyar» y muestran el contador por separado. La identidad del autor no se muestra en publicaciones anónimas.
- El detalle y el diálogo muestran «Apoyo registrado» cuando el servidor confirma el apoyo. Si la respuesta de la mutación es incierta, «Comprobar estado» vuelve a solicitar el detalle sin reenviar el apoyo. Un resultado negativo solo indica que el apoyo todavía no estaba confirmado al consultar.
- En `/residente/reclamos/nuevo`, el residente elige la categoría final y si publica en anónimo. Puede revisar similares o publicar de todos modos. El borrador se conserva al cerrar el diálogo y ante errores; no se vuelve a publicar automáticamente ante una respuesta incierta.
- Una creación confirmada por Rails activa una sola notificación accesible «Reclamo publicado» en el portal residente. Sigue visible al pasar al detalle, desaparece automáticamente y no se comparte entre sesiones. Abrir o volver a visitar el detalle no vuelve a disparar la notificación.
- Las sanciones permiten leer y denunciar, pero bloquean publicar y apoyar. El aviso usa el fin informado por el servidor; para levantar el bloqueo se vuelve a consultar `me`. Los errores de validación, lenguaje y cupo se distinguen por código y campos estructurados, no por el mensaje del servidor.
- «Denunciar reclamo» permite elegir el motivo y confirmarlo desde el detalle o el diálogo de similares. No se puede denunciar un reclamo propio ni enviar una segunda denuncia para el mismo reclamo. «Reclamo denunciado» indica que queda al menos una denuncia pendiente; no cambia el estado ni el conteo de apoyos.
- Una denuncia propia pendiente deshabilita «Apoyar» en el detalle y el diálogo, sin afectar a otros residentes ni borrar un apoyo previo. «Comprobar estado de mi denuncia» vuelve a leer el detalle sin enviar un apoyo; también está disponible si Rails rechaza un intento con `PENDING_OWN_REPORT` porque el detalle estaba desactualizado.
- Un reclamo resuelto sigue consultable y conserva los apoyos. El detalle y los similares muestran «Resolución» con la explicación pública completa o un aviso si no se registró. No ofrecen apoyar ni denunciar; si una pestaña desactualizada recibe `COMPLAINT_RESOLVED`, vuelve a leer el detalle sin reenviar la acción.
- Adaptaciones de Stitch: las tarjetas no apoyan directamente. Se omiten folios, marcas de verificación, umbrales de asamblea y cuotas restantes de demostración que no entrega el contrato.

## Resumen y período

- Una sola operación `complaintStats` alimenta todos los bloques (reduce solicitudes; no es una instantánea transaccional).
- Selector: los últimos 12 meses; el mes actual llega hasta hoy. El período vive en la URL (`?from=YYYY-MM-DD&to=YYYY-MM-DD`) y se valida (fechas reales, orden, máximo 366 días). Un rango de la URL que no coincide con un mes se muestra como "Período personalizado"; uno inválido muestra un aviso y el mes actual. El período no cambia por sí solo para encontrar datos.
- "Nuevos" son los reclamos pendientes de revisión. La tasa de resolución es resueltos sobre el total de reclamos creados en el período. Con total cero los conteos muestran 0 y la tasa "Sin datos".
- Las categorías son un subconjunto (las 4 con más reclamos). La suma de apoyos corresponde a todo el período y no equivale a residentes únicos.
- No se usan `usageStats` ni `assemblyReport`.

## Gestión de reclamos (`/reclamos`)

- El filtro «Con denuncias pendientes» permite encontrarlas desde Gestión. Cada denuncia se resuelve por separado: «Descartar» no cambia la visibilidad; «Confirmar y ocultar» registra la decisión y oculta el reclamo. Si quedan otras denuncias pendientes, no se cierran automáticamente.

- Listado con filtros de categoría, estado y visibilidad (por defecto "Todos") y paginación del servidor con Anterior/Siguiente (`first/after` y `last/before`). No hay total de páginas porque el contrato no lo entrega. Filtros, página y reclamo abierto viven en la URL (`/reclamos/:id?category=&status=&visibility=&after=|before=`) y se validan; un valor inválido se ignora y se avisa. No se hereda el período del resumen.
- Desde 1280 px, listado (45 %) y detalle (55 %) lado a lado; por debajo, vistas separadas y "Volver al listado" conserva filtros y página.
- Las páginas vacías se recuperan con un plan fijo y finito, sin cambiar filtros: un cursor `after` vacío prueba `before` en la misma posición y luego la primera página; un `before` vacío prueba la primera página. Se avisa que la página se movió.
- Detalle con historial más antiguo primero, de 10 en 10 ("Cargar más cambios", sin duplicados por `id`). Tras un cambio de estado el historial se vuelve a leer desde la primera página y se avisa si había más cargado.
- Cambio de estado, ocultar (motivo obligatorio, máximo 500 caracteres Unicode) y restaurar. Nada se reintenta solo: ante una falla de red o del servidor el resultado es incierto y las acciones quedan bloqueadas hasta "Comprobar estado actual". Los mensajes de éxito salen de la respuesta del servidor.
- «Resuelto» exige una explicación de hasta 500 caracteres y avisa que será pública. El cierre es definitivo: se retira el formulario de estado, no el historial ni la moderación. Las denuncias pendientes no cambian al resolver.
- Borradores y envíos pendientes: cualquier navegación (otro reclamo, filtros, página, otra pantalla, recarga) pide confirmación mediante el guard de la ruta (`runGuardsAndResolvers: 'always'`) y `beforeunload`. Salir con un envío pendiente no cancela necesariamente la operación en el servidor.
- Desde el detalle del resumen, "Gestionar este reclamo" lleva el origen validado en el *navigation state* para ofrecer "Volver al detalle del resumen" con el mismo período.

## Casos de aceptación del cierre

Ejecutar con una cuenta administrativa, dos residentes que no sean autores y un reclamo histórico resuelto sin explicación pública. Abrir las pestañas desactualizadas antes de cerrar el reclamo.

| Batería | Caso | Resultado esperado |
|---|---|---|
| Administrador | Elegir «Resuelto» e intentar guardar con la explicación vacía o solo con espacios; luego ingresar una válida. | No se guarda sin explicación. Se advierte que el texto es público; al cerrar se registra una sola entrada y desaparece el selector de estado. |
| Administrador | Intentar un cambio desde otra pestaña abierta antes del cierre. | Rails devuelve `COMPLAINT_RESOLVED`, se actualiza el detalle y no se reenvía la mutación. |
| Administrador | Cerrar con una denuncia pendiente, revisarla, ocultar y restaurar. | La denuncia sigue pendiente hasta que se revisa. Al restaurar se mantienen el estado, la fecha, la explicación y el historial. |
| Residente (R17) | Abrir el detalle y el diálogo de similares después del cierre, a 390 y 1440 px. | «Resolución» muestra todo el texto sin desbordamiento. La tarjeta conserva «Resuelto» y «Ver detalle». No aparecen acciones de apoyo ni denuncia. |
| Residente (R18) | Intentar apoyar y denunciar desde pestañas abiertas antes del cierre. | Ambas reciben `COMPLAINT_RESOLVED`; no se registra ni reenvía ninguna acción. Se actualiza el detalle. |
| Residente (R19) | Abrir un reclamo histórico resuelto sin explicación pública. | Se lee «No se registró una explicación para esta resolución». Las notas privadas no aparecen. |

## Reporte para la asamblea (`/asamblea`)

- Una sola operación `assemblyReport` (mismas cifras que el resumen, calculadas por el mismo código del backend): comunidad, período efectivo, `generatedAt`, estados, categorías y los 10 reclamos con más apoyos. No usa `usageStats`. La pantalla se carga de forma diferida.
- El período se elige con el mismo selector del resumen (`PeriodController` + `cp-period-select`): 12 meses, mes actual hasta hoy, `from`/`to` validados y "Período personalizado". «Asamblea» y «Resumen» del sidebar y «Volver al panel» conservan el período.
- «Generado el» es el `generatedAt` de la respuesta mostrada (no cambia al imprimir); «Generado por» es el nombre de la sesión. No hay «datos de demostración» ni configuración para mostrarlos.
- Se listan todas las categorías con reclamos, en el orden del backend. El ranking es de 10 filas y avisa cuando hay más reclamos en el período. Los apoyos no son residentes únicos.
- Los reclamos visibles con denuncias pendientes conservan sus cifras y posición en los rankings de Resumen y Asamblea. Llevan la marca «Denuncia pendiente», también en la impresión de Asamblea. Los ocultos siguen excluidos.
- **Impresión**: un único botón «Imprimir reporte» (`window.print()`; se puede guardar como PDF desde el diálogo), deshabilitado en carga y error. `@media print` en A4 oculta la navegación y los controles, restaura la tabla real con su encabezado repetido (aunque se imprima desde una ventana angosta), evita cortes dentro de tarjetas y filas, y usa bordes y tramas en lugar de depender del color de fondo.

## Diferencias con las referencias visuales

- Reporte para la asamblea: se omiten «Datos de demostración», dirección y foto de perfil, «Administrador responsable» (se usa «Generado por»), «Vista previa para impresión», Participación, «Catálogo consistente», «Prioridad ciudadana», las descripciones de categorías, los subtítulos bajo cada reclamo y el «55 % en gestión o resueltos». El selector de período va en la barra de acciones, no en la cabecera.

- Gestión de reclamos: se omiten el indicador de datos de demostración, el selector de período, los IDs `REC-…`, "Mostrando 1-4 de 40", la paginación numerada, "En gestión →", Participación y Asamblea. Las tarjetas muestran además la marca "Oculto". El estado se cambia con un selector nativo, como en la referencia.

- Contraste: botones y enlaces usan `#047857` (en lugar de `#059669`) para cumplir AA con texto blanco. Los textos de chips ámbar son más oscuros por la misma razón.
- Sidebar de 18 rem (288 px) como en las capturas (DESIGN.md indica 260 px); desde 1024 px es fijo y por debajo es un drawer.
- El selector de período está en el encabezado de la página, no en la barra superior.
- Se omiten los datos que la API no entrega: etiqueta de "datos de demostración", ubicación del condominio, identificadores `REC-…`, última actualización, técnicos.

Recursos y licencias: `LICENSES.md`.
