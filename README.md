# Community Pulse

Community Pulse es un buzón de reclamos y sugerencias para condominios. Esta API usa Rails 8 en modo API, PostgreSQL y `graphql-ruby`. Las reglas de trabajo del proyecto están en `AGENTS.md`.

## Requisitos

- Ruby en la versión indicada en `.ruby-version`.
- PostgreSQL en ejecución local y el cliente `libpq` para compilar la gema `pg`.
- Un rol de PostgreSQL con permiso `CREATEDB`. No necesita `SUPERUSER`.

## Preparar la base de datos

```bash
bin/rails db:migrate        # desarrollo
bin/rails db:test:prepare   # base de test a partir de db/schema.rb
```

`db/schema.rb` se genera con Rails al migrar. No se edita a mano.

## Pruebas

```bash
bin/rails test                                # suite completa
bin/rails test test/models/user_test.rb       # un archivo
```

Con más de 50 pruebas, Rails las ejecuta en paralelo y crea una base de test por proceso (por eso el rol necesita `CREATEDB`).

### Datos de prueba

No se usan fixtures. Cada prueba crea sus datos con Active Record dentro de su propia transacción, que se revierte al terminar, en orden de dependencias (por ejemplo, edificio, usuario, reclamo). Así se conservan las claves foráneas y las restricciones de la base.

- `test/test_helper.rb` define helpers como `create_building`, `create_user(building:)` y `create_complaint(user:)`, que aceptan atributos para sobrescribir los valores por defecto.
- Cada archivo de prueba prepara lo que necesita en un bloque `setup`:

```ruby
setup do
  @building = create_building
  @resident = create_user(building: @building, email: "resident@example.com")
end
```

- `assert_database_error` comprueba que PostgreSQL rechaza una operación (restricción `NOT NULL`, índice único, clave foránea o `CHECK`) y aísla el error en un savepoint para poder seguir usando la transacción de la prueba.

La suite se verificó con un rol de PostgreSQL sin `SUPERUSER` y con `CREATEDB`. El estado del CI remoto en GitHub Actions no se verificó.

## Estilo y seguridad

```bash
bin/rubocop
bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error
bin/bundler-audit
```

RuboCop usa las reglas `rubocop-rails-omakase` definidas en `.rubocop.yml`.

## Datos de demostración (seeds)

```bash
bin/rails db:seed           # carga categorías y datos de demostración
bin/rails db:seed:replant   # CUIDADO: trunca todas las tablas del entorno actual y vuelve a sembrar
```

- Las **8 categorías globales** (agua, luz, ascensores, ruido, seguridad, áreas comunes, limpieza y otros) se crean en todos los entornos.
- Los **datos de demostración** solo se crean en `development` y `test`: 2 comunidades, 11 usuarios y 40 reclamos con estados, anonimato, ocultamiento, apoyos e historial. Todos son ficticios.
- Los seeds son idempotentes: repetir `bin/rails db:seed` no duplica ni borra registros, conserva los cambios manuales y solo reconcilia `supports_count` de los reclamos de demostración cuando difiere del número real de apoyos. Las categorías existentes conservan su nombre y sus keywords.
- Los apoyos y el historial de un reclamo de demostración se crean junto con el reclamo; el primer apoyo automático y el contador sincronizado se implementarán en un incremento posterior.
- Los seeds no crean tokens de sesión, sanciones, incidentes de moderación ni eventos de uso.

### Credenciales ficticias (solo uso local)

Datos inventados para demostración en bases de desarrollo y test. No son credenciales reales y no deben usarse fuera de un entorno local.

| Comunidad | Rol | Email |
|---|---|---|
| Condominio Torres del Sol (demo) | Administrador | `marcos.vidal@demo.example` |
| Condominio Torres del Sol (demo) | Residentes | `ana.morales@demo.example`, `bruno.salazar@demo.example`, `camila.rojas@demo.example`, `diego.fuentes@demo.example`, `elena.paredes@demo.example` |
| Condominio Vista Verde (demo) | Administrador | `lucia.herrera@demo.example` |
| Condominio Vista Verde (demo) | Residentes | `fabian.soto@demo.example`, `gabriela.nunez@demo.example`, `hector.lagos@demo.example`, `irene.campos@demo.example` |

Contraseña de demostración para los once usuarios: `demo-pulse-2026`.

## Autenticación por GraphQL

Todas las operaciones van por `POST /graphql`. Solo `signIn` es público; `me` y `signOut` requieren una sesión válida. La sesión es un token aleatorio que viaja en `Authorization: Bearer <token>`. En la base solo se guarda su digest SHA-256 (`auth_tokens.token_digest`), nunca el token.

### Contrato

```graphql
type Query    { me: User! }
type Mutation {
  signIn(email: String!, password: String!): SignInPayload!
  signOut: SignOutPayload!
}
type SignInPayload  { token: String!  expiresAt: ISO8601DateTime!  user: User! }
type SignOutPayload { success: Boolean! }
type User     { id: ID!  name: String!  email: String!  role: String!  unit: String  building: Building! }
type Building { id: ID!  name: String! }
```

- `signIn` normaliza el email con la regla de `User` (sin espacios y en minúsculas). Cada inicio de sesión crea una sesión independiente. El token en claro solo se devuelve en esa respuesta.
- `signOut` elimina únicamente el registro `AuthToken` de la sesión actual. Las demás sesiones del usuario siguen vigentes y el token revocado falla en la siguiente petición.
- Una sesión es válida mientras `expires_at > ahora`. En el instante exacto del vencimiento ya no sirve.
- `last_used_at` se fija al iniciar sesión y se actualiza como máximo cada cinco minutos.
- Los errores GraphQL responden con HTTP 200 y un `extensions.code` estable:

| Código | Cuándo ocurre |
|---|---|
| `UNAUTHENTICATED` | Cabecera ausente o malformada, token desconocido, vencido o revocado |
| `INVALID_CREDENTIALS` | Email o contraseña incorrectos (mismo mensaje en ambos casos) |
| `INVALID_VARIABLES` | `variables` no es un objeto JSON válido (HTTP 400) |

- Los campos raíz de `Query` y `Mutation` exigen sesión por defecto; un campo nuevo es público solo si se declara `authenticated: false` (ver `Types::RootField`).
- Se retiraron `testField`, `node` y `nodes` del generador porque ningún tipo los usaba y `node` permitía buscar cualquier objeto por GlobalID sin autorización. La introspección sigue disponible.

### Duración de la sesión

La sesión dura siete días por defecto. La variable de entorno `AUTH_SESSION_TTL_DAYS` la cambia:

| Aspecto | Valor |
|---|---|
| Valor por defecto | `7` (días) |
| Valores válidos | números enteros de **1 a 3650** días (10 años como máximo) |
| Valores rechazados | `0`, negativos, decimales (`1.5`), notación científica (`1e3`), texto, vacío, con espacios y más de 3650 |
| Si es inválido | la aplicación **no arranca** y muestra `AUTH_SESSION_TTL_DAYS must be a whole number of days between 1 and 3650 (got "...")` |

El límite superior evita que un valor desmedido rompa el `INSERT` de `expires_at` en PostgreSQL. La constante es `AuthToken::MAX_SESSION_TTL_DAYS`.

```bash
AUTH_SESSION_TTL_DAYS=14 bin/rails server
```

### Ejemplos con curl

Requieren `curl` y Ruby (el mismo del proyecto, que se usa para armar y leer el JSON). Se usan las cuentas ficticias de la sección de seeds (`bin/rails db:seed` en desarrollo) y variables de entorno para no pegar el email, la contraseña ni el token dentro de los comandos. Ejecuta los bloques en orden, en la misma terminal.

Primero levanta el servidor en otra terminal:

```bash
bin/rails server
```

Luego, en la terminal de los ejemplos, define las variables y un ayudante para mostrar JSON legible:

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_EMAIL=ana.morales@demo.example
export PULSE_PASSWORD=demo-pulse-2026
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
```

**1. Iniciar sesión**

```bash
RESPONSE=$(ruby -rjson -e 'puts JSON.generate(
  query: "mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token expiresAt user { id name role unit building { name } } } }",
  variables: { email: ENV["PULSE_EMAIL"], password: ENV["PULSE_PASSWORD"] }
)' | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' --data @-)

# Muestra la respuesta sin el token
echo "$RESPONSE" | ruby -rjson -e 'data = JSON.parse(STDIN.read); data.dig("data", "signIn")&.delete("token"); puts JSON.pretty_generate(data)'

PULSE_TOKEN=$(echo "$RESPONSE" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")')
```

**2. Consultar `me`**

```bash
curl -sS "$PULSE_URL" \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer $PULSE_TOKEN" \
  --data '{"query":"{ me { id name email role unit building { id name } } }"}' | pretty
```

Sin cabecera, o con un token inválido, vencido o revocado, la respuesta es `{"errors":[{"message":"Debes iniciar sesión para continuar.", ... "extensions":{"code":"UNAUTHENTICATED"}}],"data":null}`.

**3. Cerrar sesión**

```bash
curl -sS "$PULSE_URL" \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer $PULSE_TOKEN" \
  --data '{"query":"mutation { signOut { success } }"}' | pretty
```

Repetir el paso 2 con el mismo token devuelve `UNAUTHENTICATED`. Al terminar, limpia las variables:

```bash
unset PULSE_TOKEN PULSE_PASSWORD RESPONSE
```

### Logs y datos sensibles

`query` y `variables` se filtran de los logs de Rails, así que ni las contraseñas escritas como literales ni las enviadas como variables aparecen en `Parameters:`. Los errores de `variables` no se reflejan en la respuesta ni en el log. Las consultas SQL sobre `auth_tokens` se ejecutan sin registrarse en el log porque, con las etiquetas de consulta activas, Rails escribe los valores en el SQL y aparecería el digest del token.

### Pendiente

Las sesiones vencidas no se eliminan automáticamente: sus filas se acumulan hasta que se implemente una limpieza.

## Reclamos, apoyos y anonimato por GraphQL

### Contrato

```graphql
type Query {
  categories: [Category!]!
  complaints(categoryId: ID, status: ComplaintStatus, first: Int, after: String, last: Int, before: String): ComplaintConnection!
  complaint(id: ID!): Complaint!
}
type Mutation {
  createComplaint(title: String!, description: String!, categoryId: ID!, anonymous: Boolean = false): CreateComplaintPayload!
  supportComplaint(complaintId: ID!): SupportComplaintPayload!
}
type CreateComplaintPayload  { complaint: Complaint! }
type SupportComplaintPayload { complaint: Complaint! }

type Category { id: ID!  name: String!  slug: String! }
enum ComplaintStatus { NEW  IN_REVIEW  IN_PROGRESS  RESOLVED }
type Complaint {
  id: ID!  title: String!  description: String!  status: ComplaintStatus!
  anonymous: Boolean!  supportsCount: Int!  createdAt: ISO8601DateTime!
  category: Category!
  author: ComplaintAuthor            # null si anonymous es true
}
type ComplaintAuthor { name: String!  unit: String }
```

Todas las operaciones exigen sesión. Las palabras clave (`keywords`) de las categorías no se exponen.

### Reglas

- **Roles.** Solo los **residentes** crean reclamos y los apoyan; un administrador recibe `FORBIDDEN` (se comprueba antes de buscar el reclamo). Residentes y administradores consultan los reclamos visibles de **su** comunidad. `signIn` y `signOut` siguen disponibles para los administradores.
- **Servidor decide.** `createComplaint` solo acepta `title`, `description`, `categoryId` y `anonymous`. El autor y la comunidad salen del usuario autenticado, el estado inicial es `NEW` y `supportsCount` empieza en 1. Cualquier otro argumento (`userId`, `buildingId`, `status`, `supportsCount`, `hiddenAt`…) falla en la validación de GraphQL y no escribe nada.
- **Límites.** `title` hasta 150 caracteres y `description` hasta 2000, después de quitar espacios en los extremos. Se revisaron los seeds y los 40 reclamos de la base de desarrollo: ninguno se acerca al límite (máximos de 43 y 72 caracteres).
- **IDs estrictos.** Un ID debe ser un entero positivo canónico. `"12abc"`, `" 12"`, `"12.0"` o `"-12"` nunca se interpretan como el reclamo 12.
- **Ocultos.** Los reclamos ocultos no aparecen en el listado (tampoco para administradores) ni se pueden consultar o apoyar. Su gestión llega en un incremento posterior.
- **Errores** (HTTP 200, mensaje en español y `extensions.code` estable):

| Código | Cuándo ocurre |
|---|---|
| `UNAUTHENTICATED` | Falta una sesión válida |
| `FORBIDDEN` | Un administrador intenta crear o apoyar un reclamo |
| `NOT_FOUND` | Detalle o apoyo de un reclamo inexistente, oculto, de otra comunidad o con ID mal formado. **La respuesta es idéntica en los cuatro casos** |
| `VALIDATION_ERROR` | Título o descripción vacíos o demasiado largos, o categoría inexistente. `extensions.details` indica el campo y el tipo de error: `{"title": ["too_long"]}`, `{"categoryId": ["not_found"]}` |
| `INVALID_PAGINATION` | `first` o `last` negativos, o un cursor inválido |

### Anonimato

El autor siempre se guarda en la base. Si `anonymous` es `true`, `author` es `null` en consultas **y** en los payloads de las mutaciones, para cualquier usuario: otro residente, el propio autor y el administrador. Si es `false`, `author` solo contiene `name` y `unit`; no hay `id`, email ni rol. Los apoyos se exponen únicamente como número (`supportsCount`): no existe ningún campo que lleve a quienes apoyaron. `anonymous` es falso por defecto y el residente puede activarlo de forma voluntaria.

### Apoyos y contador

El autor cuenta como primer apoyo y cada residente apoya una sola vez. Repetir un apoyo devuelve éxito sin duplicarlo ni incrementar el contador.

`supports_count` se mantiene de forma explícita, sin callbacks (los seeds escriben apoyos y contador por su cuenta y un callback los contaría dos veces). Por eso **toda escritura de apoyos de la aplicación debe pasar por `Complaint.open_for!` o `Complaint.support!`**, que cambian `complaint_supports` y `supports_count` juntos, dentro de una transacción. Crear un `ComplaintSupport` directamente deja el contador desfasado. El método interno `add_support_from!` es privado y exige estar dentro de esa transacción.

- `open_for!` crea el reclamo y el primer apoyo del autor en una sola transacción; si falla cualquier escritura se revierte todo.
- `support!` bloquea la fila del reclamo (`SELECT … FOR UPDATE`) antes de decidir, de modo que los reintentos y las solicitudes concurrentes se serializan. Incrementa el contador con un `UPDATE` atómico. El índice único `[complaint_id, user_id]` queda como última barrera.
- Ambos métodos exigen un usuario residente (`Complaint::ResidentRequiredError`).

### Listado y paginación

Orden fijo `created_at` descendente y `id` descendente. Conexión estilo Relay (`first`/`after`, `last`/`before`, `nodes`, `pageInfo`) con 20 resultados por defecto y 50 como máximo: pedir más devuelve 50. Filtros opcionales por `categoryId` (una categoría desconocida o mal formada no coincide con nada) y por `status`. El listado carga categoría y autor con precarga, así que el número de consultas no crece con el tamaño de la página.

**Limitación.** Los cursores son posiciones: si se crean reclamos entre dos páginas, la página siguiente puede repetir un elemento ya visto. Una paginación por clave `(created_at, id)` lo evitaría y queda como mejora posible.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, y la base de desarrollo con los seeds (`bin/rails db:seed`). Los ejemplos **crean datos en esa base**; el último bloque borra solo lo que ellos crearon. Con el servidor levantado (`bin/rails server`), define las variables y dos funciones: `pretty` muestra JSON legible y `gql` envía una operación (el JSON lo arma Ruby, así las comillas del texto no importan).

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD=demo-pulse-2026
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
# uso: gql 'consulta' '{"variable":"valor"}' [token]   (por defecto usa $PULSE_TOKEN)
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
token_of() { ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")'; }
SIGN_IN='mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }'
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"ana.morales@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
PULSE_TOKEN_2=$(gql "$SIGN_IN" "{\"email\":\"bruno.salazar@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
```

**Categorías** (catálogo global) y la primera de ellas:

```bash
gql 'query { categories { id name slug } }' | pretty
CATEGORY_ID=$(gql 'query { categories { id } }' | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "categories", 0, "id")')
```

**Crear un reclamo** (Ana, residente de Torres del Sol) y uno anónimo. El primero devuelve su nombre y unidad en `author`; el segundo, `author: null`:

```bash
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!, $anonymous: Boolean) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId, anonymous: $anonymous) {
    complaint { id title status anonymous supportsCount category { name } author { name unit } }
  }
}'
RESPONSE=$(gql "$CREATE" "{\"title\":\"Luz fundida en el pasillo\",\"description\":\"El foco del piso 3 no enciende\",\"categoryId\":\"$CATEGORY_ID\"}")
echo "$RESPONSE" | pretty
COMPLAINT_ID=$(echo "$RESPONSE" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "createComplaint", "complaint", "id")')

RESPONSE=$(gql "$CREATE" "{\"title\":\"Ruido en la madrugada\",\"description\":\"Música alta pasada la medianoche\",\"categoryId\":\"$CATEGORY_ID\",\"anonymous\":true}")
echo "$RESPONSE" | pretty
ANONYMOUS_ID=$(echo "$RESPONSE" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "createComplaint", "complaint", "id")')
```

**Listar con filtros** (los 3 más recientes de la categoría y el estado indicados) y **ver el detalle**:

```bash
LIST='query($categoryId: ID, $status: ComplaintStatus, $first: Int) {
  complaints(categoryId: $categoryId, status: $status, first: $first) {
    nodes { id title status anonymous supportsCount author { name unit } }
    pageInfo { hasNextPage endCursor }
  }
}'
gql "$LIST" "{\"categoryId\":\"$CATEGORY_ID\",\"status\":\"NEW\",\"first\":3}" | pretty

gql 'query($id: ID!) { complaint(id: $id) { id title description supportsCount author { name unit } } }' "{\"id\":\"$COMPLAINT_ID\"}" | pretty
```

**Apoyar** como otro residente (Bruno). Repetir el apoyo devuelve éxito y el contador no cambia (queda en 2):

```bash
SUPPORT='mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id supportsCount } } }'
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
```

**Un ID mal formado o inexistente** produce el mismo `NOT_FOUND` (con `"12abc"` nunca se consulta el reclamo 12):

```bash
gql 'query($id: ID!) { complaint(id: $id) { id } }' "{\"id\":\"${COMPLAINT_ID}abc\"}" | pretty
```

**Limpieza.** Cierra las dos sesiones y borra solo los dos reclamos creados arriba, con sus apoyos. Es un borrado manual pensado únicamente para la base de desarrollo; la aplicación nunca borra reclamos:

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN_2" | pretty
COMPLAINT_IDS="$COMPLAINT_ID $ANONYMOUS_ID" bin/rails runner '
  ids = ENV["COMPLAINT_IDS"].split.map(&:to_i)
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: ids).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: ids).delete_all}"
'
unset PULSE_TOKEN PULSE_TOKEN_2 PULSE_PASSWORD COMPLAINT_ID ANONYMOUS_ID CATEGORY_ID COMPLAINT_IDS RESPONSE
```

## Estadísticas y reporte de asamblea por GraphQL

Solo los **administradores** consultan `complaintStats` (panel) y `assemblyReport` (resumen listo para imprimir). Ambos calculan sus cifras con el mismo código (`ComplaintReport`), así que los totales coinciden. La interfaz imprimible y la exportación no existen todavía: por ahora el reporte se entrega como datos.

### Contrato

```graphql
type Query {
  complaintStats(from: ISO8601Date, to: ISO8601Date, topLimit: Int = 10): ComplaintStats!
  assemblyReport(from: ISO8601Date, to: ISO8601Date, topLimit: Int = 10): AssemblyReport!
}

type ReportPeriod    { from: ISO8601Date!  to: ISO8601Date!  timeZone: String!  days: Int! }
type StatusCount     { status: ComplaintStatus!  count: Int! }
type CategoryCount   { category: Category!  count: Int! }
type WeeklyCount     { weekStart: ISO8601Date!  weekEnd: ISO8601Date!  count: Int! }
type RankedComplaint {
  id: ID!  title: String!  category: Category!  status: ComplaintStatus!
  anonymous: Boolean!  createdAt: ISO8601DateTime!  affectedCount: Int!
}

type ComplaintStats {
  period: ReportPeriod!
  totalComplaints: Int!
  supportsSum: Int!
  byStatus: [StatusCount!]!
  byCategory: [CategoryCount!]!
  weekly: [WeeklyCount!]!
  topComplaints: [RankedComplaint!]!
}
type AssemblyReport {
  community: Building!
  period: ReportPeriod!
  generatedAt: ISO8601DateTime!
  totalComplaints: Int!
  statusTotals: [StatusCount!]!
  categories: [CategoryCount!]!
  prioritizedComplaints: [RankedComplaint!]!
}
```

`RankedComplaint` no tiene `author`, `description` ni ningún camino a `User`, a la unidad o a quienes apoyaron. Los reclamos anónimos cuentan igual que los demás en todas las cifras; su identidad nunca aparece.

### Acceso y errores

Los errores llegan con HTTP 200 y un `extensions.code` estable:

| Código | Cuándo ocurre |
|---|---|
| `UNAUTHENTICATED` | Falta una sesión válida (ausente, vencida o revocada) |
| `FORBIDDEN` | Un residente consulta el panel o el reporte |
| `INVALID_PERIOD` | Período invertido (`details.reason = "inverted"`) o de más de 366 días (`"too_long"`) |
| `VALIDATION_ERROR` | `topLimit` fuera de 1 a 50: `{"topLimit": ["out_of_range"]}` |

Una fecha mal formada (`"2026-13-40"`, `"hola"`) la rechaza el escalar `ISO8601Date` con el error estándar de GraphQL, sin código propio y antes de ejecutar la consulta. Por eso una petición sin sesión que además trae una fecha mal formada recibe ese error y no `UNAUTHENTICATED`; no se filtra ningún dato. Con fechas válidas, primero se comprueban la sesión y el rol y después el período.

La comunidad sale siempre del administrador autenticado: ningún argumento permite elegir otra. Se incluyen solo los reclamos **visibles** (`Complaint.visible_in`); los ocultos quedan fuera de todas las cifras y listas.

### Período y zona horaria

`from` y `to` son días de calendario, ambos **incluidos**, interpretados en `America/Santiago`. La respuesta devuelve el período efectivo y la zona en `period`.

| Argumentos | Período efectivo |
|---|---|
| ninguno | los últimos 90 días, hoy incluido (`to` = hoy, `from` = hoy − 89) |
| solo `from` | de `from` hasta hoy |
| solo `to` | los 90 días que terminan en `to` (`from` = `to` − 89) |
| ambos | los indicados |

- **Hoy** se calcula en America/Santiago, no en UTC: a las 22:30 del 15 de junio en Santiago ya es 16 de junio en UTC, pero "hoy" sigue siendo el 15.
- Se acepta cualquier fecha, también futura (devuelve ceros). Se rechaza `from > to` y los períodos de más de **366 días** contando ambos extremos (`INVALID_PERIOD`). Con solo `from` anterior a hoy − 365 días el período también excede el máximo.
- Se filtra por `created_at` del reclamo con el intervalo `[inicio local de from, inicio local del día siguiente a to)`, con el fin excluido. Un reclamo de las 23:59:59 de `to` entra; uno de las 00:00:00 del día siguiente no. Los días de cambio de horario (25 y 23 horas) quedan bien delimitados: el 4 de abril de 2026 dura 25 horas y el 6 de septiembre de 2026, 23.
- `complaints.created_at` es `timestamp without time zone` y guarda UTC. La agrupación semanal lo lee como UTC y lo convierte a America/Santiago (`(created_at AT TIME ZONE 'UTC') AT TIME ZONE 'America/Santiago'`); el filtro compara con los mismos instantes. `config.time_zone` de Rails no cambia.

### Definiciones de las métricas

Todas se calculan sobre los reclamos visibles de la comunidad creados dentro del período.

| Métrica | Definición |
|---|---|
| `totalComplaints` | **Número de reclamos.** Cantidad de filas, anónimos incluidos. |
| `affectedCount` (por reclamo) | **Afectados por reclamo:** apoyos únicos del reclamo, su autor incluido (`supports_count`). Cada residente cuenta una vez por reclamo. |
| `supportsSum` | **Suma de apoyos entre reclamos:** suma de `supports_count`. Un residente que apoya varios reclamos se cuenta **una vez por cada reclamo**, así que **no equivale a residentes únicos**. |
| `byStatus` / `statusTotals` | Reclamos por **estado actual** al consultar, entre los creados en el período. Siempre trae los cuatro estados (`NEW`, `IN_REVIEW`, `IN_PROGRESS`, `RESOLVED`), con 0 si no hay. No hay historial de estados. |
| `byCategory` / `categories` | Reclamos por categoría. Incluye todo el catálogo global, con 0 en las categorías sin reclamos. Orden: cantidad descendente, luego nombre e id ascendentes. |
| `weekly` | Reclamos creados por semana de lunes a domingo en America/Santiago. Incluye las semanas sin reclamos, con 0. La primera y la última semana se acotan al período (`weekStart` = el mayor entre el lunes y `from`; `weekEnd` = el menor entre el domingo y `to`). |
| `topComplaints` / `prioritizedComplaints` | Reclamos con más apoyos primero. Desempate: `created_at` descendente y luego `id` descendente. |

**Semanas parciales.** Un período de 366 días que empieza en domingo abarca **54 semanas**: la primera y la última tienen un solo día. Los conteos de las semanas siempre suman `totalComplaints`.

`topLimit` define el tamaño del ranking: de 1 a 50, 10 por defecto. Un valor fuera de rango se rechaza; `null` equivale a no indicarlo. Las consultas son agregaciones en PostgreSQL (estados, categorías, semanas) más el ranking con precarga de categorías, de modo que su número no crece con la cantidad de reclamos.

### Ejemplos con curl y Ruby

Requieren la base de desarrollo con los seeds y el servidor levantado (`bin/rails server`). Solo **leen** datos; abren sesiones del administrador y el último bloque las cierra. El comando `gql` es el mismo de la sección de reclamos.

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD=demo-pulse-2026
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
token_of() { ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")'; }
SIGN_IN='mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }'
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"marcos.vidal@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
PULSE_TOKEN_RESIDENT=$(gql "$SIGN_IN" "{\"email\":\"ana.morales@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
```

**Panel** con el período por defecto (últimos 90 días) y con un período explícito de dos semanas:

```bash
STATS='query($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
  complaintStats(from: $from, to: $to, topLimit: $topLimit) {
    period { from to timeZone days }
    totalComplaints supportsSum
    byStatus { status count }
    byCategory { category { name } count }
    weekly { weekStart weekEnd count }
    topComplaints { id title status anonymous affectedCount category { name } }
  }
}'
gql "$STATS" '{}' | pretty
FROM=$(date -d '27 days ago' +%F); TO=$(date +%F)   # los seeds son recientes: se usan fechas relativas a hoy
gql "$STATS" "{\"from\":\"$FROM\",\"to\":\"$TO\",\"topLimit\":3}" | pretty
```

**Reporte de asamblea** del mismo período:

```bash
REPORT='query($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
  assemblyReport(from: $from, to: $to, topLimit: $topLimit) {
    community { name }
    period { from to timeZone days }
    generatedAt totalComplaints
    statusTotals { status count }
    categories { category { name } count }
    prioritizedComplaints { title status affectedCount category { name } }
  }
}'
gql "$REPORT" "{\"from\":\"$FROM\",\"to\":\"$TO\",\"topLimit\":5}" | pretty
```

**Errores:** un residente (`FORBIDDEN`), un período invertido y uno excesivo (`INVALID_PERIOD`) y un `topLimit` fuera de rango:

```bash
gql "$STATS" '{}' "$PULSE_TOKEN_RESIDENT" | pretty
gql "$STATS" '{"from":"2026-06-12","to":"2026-06-11"}' | pretty
gql "$STATS" '{"from":"2026-01-01","to":"2027-01-02"}' | pretty
gql "$STATS" '{"topLimit":51}' | pretty
```

**Ruby** (sin dependencias; inicia sesión, consulta el panel y cierra la sesión):

```ruby
require "date"
require "json"
require "net/http"

uri = URI(ENV.fetch("PULSE_URL", "http://localhost:3000/graphql"))

post = lambda do |query, variables = {}, token = nil|
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json")
  request["Authorization"] = "Bearer #{token}" if token
  request.body = JSON.generate(query: query, variables: variables)
  JSON.parse(Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }.body)
end

sign_in = "mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }"
token = post.call(sign_in, { email: "marcos.vidal@demo.example", password: ENV.fetch("PULSE_PASSWORD") })
            .dig("data", "signIn", "token")

stats = post.call(<<~GRAPHQL, { from: (Date.today - 27).iso8601, to: Date.today.iso8601 }, token)
  query($from: ISO8601Date, $to: ISO8601Date) {
    complaintStats(from: $from, to: $to) {
      period { from to timeZone days }
      totalComplaints supportsSum
      byStatus { status count }
      weekly { weekStart weekEnd count }
    }
  }
GRAPHQL
puts JSON.pretty_generate(stats)

post.call("mutation { signOut { success } }", {}, token)
```

**Limpieza.** Cierra las sesiones abiertas arriba. Estos ejemplos no crean reclamos ni otros datos:

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN_RESIDENT" | pretty
unset PULSE_TOKEN PULSE_TOKEN_RESIDENT PULSE_PASSWORD
```

## Decisiones de modelo

- **Comunidad del usuario inmutable.** `User.building_id` es de solo lectura (`attr_readonly`) después de crear el registro. Los reclamos, apoyos, incidentes, sanciones y eventos validan que sus usuarios pertenezcan a la misma comunidad; si un usuario cambiara de comunidad, esos registros quedarían incoherentes. En la versión de Rails instalada, intentar asignar `building_id` o `building` a un usuario persistido lanza `ActiveRecord::ReadonlyAttributeError`, y `update_column`/`update_columns` lanzan `ActiveRecord::ActiveRecordError`. En todos los casos la comunidad guardada no cambia.
- **Coherencia entre comunidades.** Se valida en los modelos (concern `CommunityMembers`) y con claves foráneas simples. Las claves foráneas compuestas quedan para una evaluación posterior.
- **Borrado.** El historial no se borra: las relaciones de `Building`, `Category`, `User` y `Complaint` con registros dependientes usan `restrict_with_error`. Los `auth_tokens` de un usuario se eliminan con él solo si el borrado procede.
