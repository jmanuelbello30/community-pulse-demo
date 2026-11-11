---
name: rails-minitest
description: Implementa y verifica incrementos de Ruby on Rails API en Community Pulse. Úsala para modelos, migraciones, PostgreSQL, GraphQL, autenticación, autorización, lógica de negocio y pruebas Minitest.
---

# Rails y Minitest en Community Pulse

Aplica las reglas generales de `AGENTS.md`. Antes de editar, revisa `Gemfile.lock`, las migraciones o el esquema disponible, y el código y los tests cercanos al cambio. Respeta el plan aprobado para el incremento.

## Implementación

- Usa las convenciones de Rails. Deja los resolvers GraphQL centrados en el contrato y reutiliza la lógica de dominio existente. Extrae lógica solo cuando ayude a mantener el código claro o a compartir una regla.
- En las operaciones autenticadas, delimita la consulta a la comunidad del usuario antes de buscar por ID. Aplica la autorización por rol y la política de visibilidad en el punto de entrada. Reutiliza la protección de identidad para cualquier respuesta que incluya reclamos.
- Refuerza las invariantes persistentes con claves foráneas, restricciones o índices únicos donde corresponda. Usa transacciones si varias escrituras deben completarse juntas. Agrega migraciones nuevas cuando la anterior ya se aplicó o se compartió. Genera el esquema con Rails.
- Usa consultas parametrizadas y evita N+1. Usa agregaciones SQL cuando el incremento necesite estadísticas. Mantén el contrato GraphQL existente salvo que el plan autorice cambiarlo.

## Pruebas con Minitest

- Acompaña cada comportamiento nuevo o modificado con pruebas automatizadas. Usa `ActiveSupport::TestCase` para reglas de modelos o servicios y `ActionDispatch::IntegrationTest` para probar operaciones GraphQL por la ruta real. Usa datos ficticios y sigue las convenciones del repositorio para fixtures.
- Verifica un caso exitoso y los casos de fallo relevantes. En GraphQL comprueba `data` y el error o payload definido por el contrato, incluso cuando HTTP responde 200. Si una escritura debe rechazarse, verifica que tampoco modifique los datos.
- Cuando afecte a permisos, usa dos comunidades y prueba un acceso permitido y otro denegado. Cuando afecte a reclamos anónimos, verifica el resultado para residente y administrador. Cuando afecte a apoyos o sesiones, cubre duplicados o vencimiento y revocación, según corresponda.
- Corre primero `bin/rails test <ruta_del_test>` y luego `bin/rails test`. Si el workflow configurado requiere otras verificaciones para el cambio, ejecútalas cuando el entorno local lo permita. Reporta comandos, resultados y bloqueos. Distingue la verificación local del estado remoto de GitHub Actions.

Documenta en español los cambios de contrato o de uso. Mantén nombres de código, comentarios y pruebas en inglés.
