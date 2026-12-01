---
name: angular-frontend
description: Implementa y verifica el frontend Angular de Community Pulse (carpeta frontend/). Úsala para componentes, servicios, formularios, estado, integración GraphQL, sesión, estilos, accesibilidad y pruebas del cliente web.
---

# Angular en Community Pulse

Aplica las reglas generales de `AGENTS.md`. Esta skill solo cubre `frontend/`; para el backend invoca la skill `rails-minitest`. El backend manda en autorización, visibilidad y anonimato: el cliente organiza la navegación, no la protege.

## Cuándo aplicarla

Al crear o cambiar cualquier archivo de `frontend/`, sus pruebas, estilos o configuración de build.

## Antes de editar

1. Lee `frontend/package.json`, `angular.json` y `tsconfig*.json`. No fijes ni cambies versiones sin contrastarlas con `angular.dev/reference/versions` y con `node -v` del entorno donde se ejecuta (WSL, Node de Linux vía `mise`; nunca el `npm` de Windows sobre `\\wsl.localhost`).
2. Verifica los nombres y tipos reales en el esquema (`bin/rails runner 'puts CommunityPulseSchema.to_definition'`) y en `app/graphql/types/` antes de escribir una operación. No copies contratos completos al frontend: solo los campos que la pantalla consume.
3. Abre la referencia visual aprobada y `DESIGN.md`. El HTML de referencia es solo guía: no copies sus scripts, el CDN de Tailwind ni sus datos de demostración.
4. No sumes dependencias sin justificarlas en el plan. Prefiere lo que ya trae Angular.

## Estructura y código

- Organiza por responsabilidad (`core/auth`, `core/graphql`, `layout`, `features/<área>`, `shared/ui`), no por tipo de archivo. Una feature no importa de otra; lo común vive en `shared`.
- Componentes standalone, `ChangeDetectionStrategy.OnPush`, control flow nativo e `inject()`. Estado con signals; RxJS solo para flujos asíncronos (HTTP, cancelación). Las pantallas orquestan, los servicios hablan con la API y los componentes visuales reciben datos por inputs.
- Formularios reactivos tipados, con etiquetas visibles, errores ligados al campo (`aria-describedby`), envío con Enter y sin doble envío.

## Tipos y contratos

- TypeScript con `strict` y Angular con `strictTemplates`. Sin `any`, explícito ni implícito (tampoco `$any` en plantillas).
- Los datos externos no verificados son `unknown`; se estrechan con validaciones o type guards. No uses `as`, `as unknown as` ni `!` para ocultar errores de tipos; toda excepción lleva una justificación concreta en un comentario. `as const` para literales es válido.
- Define interfaces o tipos para las variables y la respuesta de cada operación, con la nulabilidad real y solo los campos solicitados. No copies el modelo ActiveRecord completo.
- Separa el contrato de la API del modelo de presentación cuando haya una transformación real, mediante mappers tipados. Reutiliza tipos compartidos cuando representan el mismo concepto; evita interfaces genéricas con muchos opcionales.
- Roles, estados y estados de carga son uniones de literales según el contrato real. Usa clases solo si aportan comportamiento (por ejemplo, errores con `instanceof`); no crees clases vacías para JSON.
- `HttpClient<T>` no valida en ejecución: comprueba en el límite de red la estructura necesaria antes de tratar los datos como válidos. Las mismas reglas rigen en pruebas y mocks.

## GraphQL y errores

- Todas las operaciones pasan por un único cliente sobre `POST /graphql`; no escribas peticiones sueltas en los componentes.
- Trata `errors` aunque HTTP sea 200, y `data: null`. Decide por `extensions.code`, nunca por el texto del mensaje.
- Distingue credenciales/permisos (`INVALID_CREDENTIALS`, `UNAUTHENTICATED`, `FORBIDDEN`), errores de dominio (`NOT_FOUND`, `INVALID_PERIOD`, `VALIDATION_ERROR`) y fallos de transporte (sin red, 5xx, respuesta inválida).
- Envía `Authorization` solo a la API propia. Nunca registres tokens, contraseñas ni variables de `signIn`. Una sola operación reduce solicitudes, pero no garantiza una instantánea transaccional.

## Sesión y respuestas obsoletas

- Estados explícitos: desconocida, válida, ausente/expirada y error temporal de red. No pintes el panel antes de conocer sesión y rol.
- La sesión se limpia por logout explícito o por `UNAUTHENTICATED`, nunca por un error de red. Al limpiarla se borran los datos privados.
- Cada sesión tiene una época. Toda respuesta se compara con la época de su solicitud antes de actuar (también el manejo de `UNAUTHENTICATED`): un error tardío de la sesión A no cierra la B, y ninguna respuesta antigua restaura o borra otra sesión.
- El logout limpia lo local de inmediato y revoca con el token capturado; su respuesta no afecta a un login posterior. Si no se confirmó la revocación, no afirmes que ocurrió.
- Nunca persistas la contraseña.

## Estilos, responsive y accesibilidad

- Usa los tokens compartidos (`src/styles/`) para colores, tipografías, espacios, radios, sombras y dimensiones de layout. Se permiten valores locales justificados (geometría de SVG, composición puntual); no repitas colores de marca como literales.
- Tipografías, iconos e ilustraciones locales. Conserva la procedencia y la licencia reales de cada recurso; no atribuyas una licencia de terceros a un icono solo porque su estilo se parezca. Sin CDN en ejecución.
- Reproduce la composición aprobada, sin plantilla genérica ni rediseño libre. Anota en el cierre cada desvío (contraste, datos inexistentes).
- No muestres datos inventados ni etiquetes como demostración sin una configuración explícita que lo indique.
- Comprueba 1440 px y 390 px: sin solapamientos ni desplazamiento horizontal, foco visible, contraste AA y navegación por teclado. Estados con texto y no solo color; gráficos con alternativa textual; carga, vacío y error con un mismo patrón.

## Pruebas y verificación

- Pruebas con mocks del cliente HTTP, nombres en inglés y centradas en comportamiento: éxito y fallos relevantes (credenciales, red, errores GraphQL con HTTP 200, expiración, respuestas fuera de orden, vacío, NOT_FOUND). Evita probar estilos o detalles de implementación.
- Desde `frontend/`, en este orden: pruebas de la zona tocada, suite completa sin watch, comprobación de tipos y de plantillas estrictas (`ngc`, no basta `tsc`), y build de producción. Usa los scripts de `package.json`.
- Reporta `npm audit` y sus hallazgos; no ejecutes `audit fix --force` ni actualizaciones generales.
- Si cambia algo visible, revísalo en un navegador real a 1440 px y 390 px, con teclado, contra Rails con datos reales de desarrollo, sin resetear ni resembrar la base. Si no puedes hacerlo, dilo; un build exitoso no lo sustituye.
- Reporta comandos, resultados reales y lo que quedó sin verificar.

Documenta en español el uso y las decisiones. Mantén código, comentarios y nombres de pruebas en inglés.
