# Community Pulse

Community Pulse es un buzón de reclamos y sugerencias para condominios. Los residentes reportan problemas y se suman a los existentes. Los administradores consultan estadísticas y preparan un reporte para la asamblea.

## Cómo trabajar

- OpenCode ejecuta un incremento a la vez. Abre el repositorio desde VS Code en WSL e inicia OpenCode desde la raíz. Antes de editar, revisa `git status --short`, el código relevante y los criterios del incremento. Distingue lo que existe en el repositorio de lo que solo figura en el plan.
- Empieza en modo Plan. Entrega en español un plan breve con archivos probables, decisiones abiertas y pruebas. Espera mi indicación de implementar. Si el plan ya fue aprobado en esta sesión, ejecuta ese plan.
- Conserva mis cambios locales. Limita el diff al incremento y sigue las convenciones existentes. Si una decisión pendiente cambia el alcance, el esquema o un contrato público, consulta antes de asumirla.
- Yo reviso el diff y manejo Git. Usa Git solo para inspección, por ejemplo `git status`, `git diff` y `git log`. El staging, los commits, los cambios de rama, las publicaciones, los pull requests y los despliegues los hago yo. Evita comandos destructivos y bases de datos fuera del entorno local de desarrollo o test.
- Mantén las respuestas, los planes, el README y la documentación del proyecto en español. Escribe en inglés los archivos y nombres de código, clases, métodos, variables, comentarios, contratos GraphQL y nombres y descripciones de tests. Los datos de ejemplo y textos dirigidos a residentes pueden estar en español.
- Al cerrar, resume el comportamiento entregado, los archivos relevantes, las pruebas ejecutadas y su resultado real. Indica las comprobaciones pendientes o bloqueadas y explica las decisiones que debo poder defender.

## Stack y alcance

- Ruby 3.4.11 como versión acordada, Rails 8 en modo API, PostgreSQL, `graphql-ruby`, `bcrypt` y Minitest. El frontend vive en `frontend/` con Angular y TypeScript (versiones fijadas en `frontend/package-lock.json`; Node 24 de Linux vía `mise`). Comprueba las versiones reales del repositorio antes de proponer cambios de entorno.
- Invoca la skill `rails-minitest` para cambios en Rails, PostgreSQL y GraphQL. Conserva las verificaciones configuradas en GitHub Actions.
- Invoca la skill `angular-frontend` para cambios en `frontend/`.
- Mantén el stack acordado. Para sumar dependencias o cambiar versiones, explica la necesidad en el plan. Las llamadas a APIs de IA, RSpec, `rswag` y `graphiql-rails` quedan fuera del alcance. OpenCode se usa como herramienta de desarrollo.
- El resumen de avance y el diagrama acordado orientan el alcance. El repositorio muestra lo implementado. Si faltan las referencias del incremento en el workspace, usa los criterios que te proporcione y pide los datos indispensables que falten.

## Reglas de dominio

- Aísla los datos por comunidad. Obtén `building_id` del usuario autenticado para las operaciones de dominio. Los permisos de administrador se limitan a su comunidad. Las categorías son un catálogo global.
- Conserva el autor del reclamo en la base. Si `anonymous` es verdadero, protege la identidad y la unidad en todas las respuestas GraphQL, incluso para administradores. Cada reclamo comienza con cero apoyos: el autor no puede apoyarlo y los demás residentes de su comunidad pueden hacerlo una sola vez. `viewerIsAuthor` solo indica si la cuenta autenticada es la autora; no revela identidad ni unidad.
- Excluye reclamos ocultos de los listados públicos, las búsquedas, las estadísticas y el reporte de asamblea. El incremento de administración define el acceso necesario para gestionar su visibilidad.
- Persiste solo el digest de los tokens de sesión y respeta su vencimiento y revocación. Mantén credenciales, tokens y datos sensibles fuera de logs, documentación y control de versiones.
- Mantén independientes los incidentes de moderación y los reclamos anónimos publicados. Los incrementos de moderación y sanciones especifican el acceso, el bloqueo y la retención del texto rechazado.
