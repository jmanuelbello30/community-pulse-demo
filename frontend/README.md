# Frontend de Community Pulse

Aplicación Angular (sin SSR) que consume la API de Rails por `POST /graphql`. Esta entrega incluye el login, la restauración y el cierre de sesión, el layout administrativo, el resumen del administrador y el detalle de reclamo de solo lectura. Las reglas de trabajo están en `AGENTS.md` y la skill `/angular-frontend`.

## Requisitos

- Node 24 de Linux. `frontend/mise.toml` lo fija para esta carpeta: `mise install` dentro de `frontend/`. Comprueba que `node` y `npm` salgan de Linux (`which node`), no de `/mnt/c`.
- Angular 22 y TypeScript 6.0.x, fijados por `package-lock.json`. Compatibilidad según `angular.dev/reference/versions`.
- Rails en `http://localhost:3000` con la base de desarrollo y los seeds cargados (ver el README de la raíz).

## Uso

```bash
cd frontend
npm ci                # instala según package-lock.json
npm start             # http://localhost:4200, con proxy de /graphql hacia Rails (proxy.conf.json)
npm run typecheck     # tipos y plantillas estrictas (ngc)
npm run test:ci       # pruebas sin watch (Vitest, el runner que genera el CLI)
npm run build         # build de producción en dist/
```

En desarrollo el navegador habla solo con `localhost:4200`; el proxy reenvía `/graphql` a Rails, por lo que no hace falta CORS. El despliegue de producción queda fuera de esta entrega.

## Estructura

- `src/app/core/graphql`: cliente único, decodificación en el borde de red, errores e interceptor.
- `src/app/core/auth`: sesión (estados, época, restauración, logout) y guards.
- `src/app/core/period`: períodos como días de calendario de America/Santiago, sin desplazamientos por UTC.
- `src/app/layout`: layout administrativo (sidebar fijo en escritorio, drawer en móvil).
- `src/app/features`: `login`, `summary`, `complaint-detail`, `session-screens`.
- `src/app/shared`: componentes visuales y modelos compartidos.
- `src/styles`: tokens (Civic Emerald) y base.

## Sesión

- El token vive en `sessionStorage` (por pestaña); la contraseña nunca se guarda. Al abrir, se restaura con `me`.
- Solo un logout explícito o `UNAUTHENTICATED` terminan la sesión; un error de red conserva el token y ofrece reintentar.
- Cada sesión tiene una época: las respuestas de una sesión anterior se descartan y no pueden cerrar ni restaurar otra.
- Los guards solo organizan la navegación; Rails sigue autorizando. Al iniciar o restaurar la sesión, `/` dirige a `/resumen` para administración o a `/residente/reclamos` para residentes. Las URLs directas también comprueban el rol.
- Si `signOut` falla, los datos locales se borran igualmente y el login avisa que no se pudo confirmar el cierre en el servidor.

## Reclamos del residente (`/residente/reclamos`)

- Listado visible de la comunidad, con filtros de categoría y estado y paginación por cursor. El detalle conserva el enlace de vuelta con filtros y página. El total se muestra como «28 apoyos»; el autor solo se muestra si la API lo devuelve y la publicación no es anónima.
- Para apoyar, el detalle y el diálogo de revisión usan `viewerHasSupported` y `supportsCount` del servidor. Si la respuesta de la mutación es incierta, «Comprobar estado» vuelve a solicitar el detalle sin reenviar el apoyo. Un resultado negativo solo indica que el apoyo todavía no estaba confirmado al consultar.
- En `/residente/reclamos/nuevo`, el residente elige la categoría final y si publica en anónimo. Puede revisar similares o publicar de todos modos. El borrador se conserva al cerrar el diálogo y ante errores; no se vuelve a publicar automáticamente ante una respuesta incierta.
- Las sanciones permiten leer y bloquean publicar y apoyar. El aviso usa el fin informado por el servidor; para levantar el bloqueo se vuelve a consultar `me`. Los errores de validación, lenguaje y cupo se distinguen por código y campos estructurados, no por el mensaje del servidor.
- Adaptaciones de Stitch: solo hay navegación Anterior/Siguiente, sin totales de páginas; las tarjetas no apoyan directamente. Se omiten folios, marcas de verificación, umbrales de asamblea y cuotas restantes de demostración que no entrega el contrato.

## Resumen y período

- Una sola operación `complaintStats` alimenta todos los bloques (reduce solicitudes; no es una instantánea transaccional).
- Selector: los últimos 12 meses; el mes actual llega hasta hoy. El período vive en la URL (`?from=YYYY-MM-DD&to=YYYY-MM-DD`) y se valida (fechas reales, orden, máximo 366 días). Un rango de la URL que no coincide con un mes se muestra como "Período personalizado"; uno inválido muestra un aviso y el mes actual. El período no cambia por sí solo para encontrar datos.
- "Nuevos" son los reclamos pendientes de revisión. La tasa de resolución es resueltos sobre el total de reclamos creados en el período. Con total cero los conteos muestran 0 y la tasa "Sin datos".
- Las categorías son un subconjunto (las 4 con más reclamos). La suma de apoyos corresponde a todo el período y no equivale a residentes únicos.
- No se usan `usageStats` ni `assemblyReport`.

## Gestión de reclamos (`/reclamos`)

- Listado con filtros de categoría, estado y visibilidad (por defecto "Todos") y paginación del servidor con Anterior/Siguiente (`first/after` y `last/before`). No hay total de páginas porque el contrato no lo entrega. Filtros, página y reclamo abierto viven en la URL (`/reclamos/:id?category=&status=&visibility=&after=|before=`) y se validan; un valor inválido se ignora y se avisa. No se hereda el período del resumen.
- Desde 1280 px, listado (45 %) y detalle (55 %) lado a lado; por debajo, vistas separadas y "Volver al listado" conserva filtros y página.
- Las páginas vacías se recuperan con un plan fijo y finito, sin cambiar filtros: un cursor `after` vacío prueba `before` en la misma posición y luego la primera página; un `before` vacío prueba la primera página. Se avisa que la página se movió.
- Detalle con historial más antiguo primero, de 10 en 10 ("Cargar más cambios", sin duplicados por `id`). Tras un cambio de estado el historial se vuelve a leer desde la primera página y se avisa si había más cargado.
- Cambio de estado, ocultar (motivo obligatorio, máximo 500 caracteres Unicode) y restaurar. Nada se reintenta solo: ante una falla de red o del servidor el resultado es incierto y las acciones quedan bloqueadas hasta "Comprobar estado actual". Los mensajes de éxito salen de la respuesta del servidor.
- Borradores y envíos pendientes: cualquier navegación (otro reclamo, filtros, página, otra pantalla, recarga) pide confirmación mediante el guard de la ruta (`runGuardsAndResolvers: 'always'`) y `beforeunload`. Salir con un envío pendiente no cancela necesariamente la operación en el servidor.
- Desde el detalle del resumen, "Gestionar este reclamo" lleva el origen validado en el *navigation state* para ofrecer "Volver al detalle del resumen" con el mismo período.

## Reporte para la asamblea (`/asamblea`)

- Una sola operación `assemblyReport` (mismas cifras que el resumen, calculadas por el mismo código del backend): comunidad, período efectivo, `generatedAt`, estados, categorías y los 10 reclamos con más apoyos. No usa `usageStats`. La pantalla se carga de forma diferida.
- El período se elige con el mismo selector del resumen (`PeriodController` + `cp-period-select`): 12 meses, mes actual hasta hoy, `from`/`to` validados y "Período personalizado". «Asamblea» y «Resumen» del sidebar y «Volver al panel» conservan el período.
- «Generado el» es el `generatedAt` de la respuesta mostrada (no cambia al imprimir); «Generado por» es el nombre de la sesión. No hay «datos de demostración» ni configuración para mostrarlos.
- Se listan todas las categorías con reclamos, en el orden del backend. El ranking es de 10 filas y avisa cuando hay más reclamos en el período. Los apoyos no son residentes únicos.
- **Impresión**: un único botón «Imprimir reporte» (`window.print()`; se puede guardar como PDF desde el diálogo), deshabilitado en carga y error. `@media print` en A4 oculta la navegación y los controles, restaura la tabla real con su encabezado repetido (aunque se imprima desde una ventana angosta), evita cortes dentro de tarjetas y filas, y usa bordes y tramas en lugar de depender del color de fondo.

## Diferencias con las referencias visuales

- Reporte para la asamblea: se omiten «Datos de demostración», dirección y foto de perfil, «Administrador responsable» (se usa «Generado por»), «Vista previa para impresión», Participación, «Catálogo consistente», «Prioridad ciudadana», las descripciones de categorías, los subtítulos bajo cada reclamo y el «55 % en gestión o resueltos». El selector de período va en la barra de acciones, no en la cabecera.

- Gestión de reclamos: se omiten el indicador de datos de demostración, el selector de período, los IDs `REC-…`, "Mostrando 1-4 de 40", la paginación numerada, "En gestión →", Participación y Asamblea. Las tarjetas muestran además la marca "Oculto". El estado se cambia con un selector nativo, como en la referencia.

- Contraste: botones y enlaces usan `#047857` (en lugar de `#059669`) para cumplir AA con texto blanco. Los textos de chips ámbar son más oscuros por la misma razón.
- Sidebar de 18 rem (288 px) como en las capturas (DESIGN.md indica 260 px); desde 1024 px es fijo y por debajo es un drawer.
- El selector de período está en el encabezado de la página, no en la barra superior.
- Se omiten los datos que la API no entrega: etiqueta de "datos de demostración", ubicación del condominio, identificadores `REC-…`, última actualización, técnicos.

Recursos y licencias: `LICENSES.md`.
