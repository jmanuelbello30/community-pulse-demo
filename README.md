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

## Frontend

El cliente web (Angular) vive en `frontend/`. Instalación, comandos, estructura de sesión y período, y diferencias con las referencias visuales están en [`frontend/README.md`](frontend/README.md). En desarrollo se ejecuta con `npm start` dentro de `frontend/` y reenvía `/graphql` a Rails en el puerto 3000.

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
type User     { id: ID!  name: String!  email: String!  role: String!  unit: String  building: Building!  activeSanction: ActiveSanction }
type ActiveSanction { startsAt: ISO8601DateTime!  endsAt: ISO8601DateTime! }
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
  viewerHasSupported: Boolean!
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
- **Ocultos.** Los reclamos ocultos no aparecen en el listado (tampoco para administradores) ni se pueden consultar o apoyar. Los administradores los gestionan con las operaciones de la sección [Gestión de reclamos por el administrador](#gestión-de-reclamos-por-el-administrador-por-graphql).
- **Errores** (HTTP 200, mensaje en español y `extensions.code` estable):

| Código | Cuándo ocurre |
|---|---|
| `UNAUTHENTICATED` | Falta una sesión válida |
| `FORBIDDEN` | Un administrador intenta crear o apoyar un reclamo |
| `NOT_FOUND` | Detalle o apoyo de un reclamo inexistente, oculto, de otra comunidad o con ID mal formado. **La respuesta es idéntica en los cuatro casos** |
| `VALIDATION_ERROR` | Título o descripción vacíos o demasiado largos, o categoría inexistente. `extensions.details` indica el campo y el tipo de error: `{"title": ["too_long"]}`, `{"categoryId": ["not_found"]}` |
| `INVALID_PAGINATION` | `first` o `last` negativos, o un cursor inválido |

### Anonimato

El autor siempre se guarda en la base. Si `anonymous` es `true`, `author` es `null` en consultas **y** en los payloads de las mutaciones, para cualquier usuario: otro residente, el propio autor y el administrador. Si es `false`, `author` solo contiene `name` y `unit`; no hay `id`, email ni rol. La API no expone la identidad de quienes apoyaron. `anonymous` es falso por defecto y el residente puede activarlo de forma voluntaria.

### Apoyos y contador

El autor cuenta como primer apoyo y cada residente apoya una sola vez. Repetir un apoyo devuelve éxito sin duplicarlo ni incrementar el contador.

`supportsCount` es el total para mostrar «28 apoyos». `viewerHasSupported` indica si existe un apoyo de la cuenta autenticada para ese reclamo y permite mostrar «Ya apoyaste este reclamo». No indica si la cuenta tiene permiso para apoyar. El autor recibe `true` tras publicar, incluso en anónimo. En las consultas administrativas el campo también se limita al apoyo de la propia cuenta. En listados o similares, pídelo solo si se puede apoyar desde la tarjeta; si no se selecciona, no se consulta la tabla de apoyos para calcularlo.

Si la respuesta de `supportComplaint` es incierta, **«Comprobar estado»** debe volver a consultar el detalle en el servidor y pedir `id`, `supportsCount` y `viewerHasSupported`. No debe reenviar la mutación automáticamente. Si la solicitud anterior sigue en curso, `false` solo indica que el apoyo aún no estaba registrado al consultar; no confirma que el envío haya fallado.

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
    complaint { id title status anonymous supportsCount viewerHasSupported category { name } author { name unit } }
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

gql 'query($id: ID!) { complaint(id: $id) { id title description supportsCount viewerHasSupported author { name unit } } }' "{\"id\":\"$COMPLAINT_ID\"}" | pretty
```

**Apoyar** como otro residente (Bruno). Repetir el apoyo devuelve éxito y el contador no cambia (queda en 2):

```bash
SUPPORT='mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id supportsCount viewerHasSupported } } }'
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
gql 'query($id: ID!) { complaint(id: $id) { id supportsCount viewerHasSupported } }' "{\"id\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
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

## Gestión de reclamos por el administrador por GraphQL

### Contrato

```graphql
enum ComplaintVisibility { VISIBLE  HIDDEN  ALL }

type Query {
  adminComplaints(categoryId: ID, status: ComplaintStatus, visibility: ComplaintVisibility = ALL,
                  first: Int, after: String, last: Int, before: String): AdminComplaintConnection!
  adminComplaint(id: ID!): AdminComplaintDetail!
}
type Mutation {
  updateComplaintStatus(complaintId: ID!, status: ComplaintStatus!, note: String): UpdateComplaintStatusPayload!
  hideComplaint(complaintId: ID!, reason: String!): HideComplaintPayload!
  restoreComplaint(complaintId: ID!): RestoreComplaintPayload!
}
type UpdateComplaintStatusPayload { complaint: AdminComplaint!  statusChange: AdminStatusChange }  # null si no hubo cambio
type HideComplaintPayload         { complaint: AdminComplaint! }
type RestoreComplaintPayload      { complaint: AdminComplaint! }

# Todos los campos de Complaint (incluido author) más los administrativos.
type AdminComplaint {
  id: ID!  title: String!  description: String!  status: ComplaintStatus!  anonymous: Boolean!
  supportsCount: Int!  createdAt: ISO8601DateTime!  category: Category!
  viewerHasSupported: Boolean!
  author: ComplaintAuthor                 # null si anonymous es true
  resolvedAt: ISO8601DateTime
  hidden: Boolean!  hiddenAt: ISO8601DateTime  hiddenReason: String
  hiddenBy: ComplaintActor                # null si anonymous es true o no está oculto
}
type AdminComplaintDetail {               # AdminComplaint más el historial
  # ...campos de AdminComplaint...
  statusHistory(first: Int, after: String, last: Int, before: String): AdminStatusChangeConnection!
}
type AdminStatusChange {
  id: ID!  fromStatus: ComplaintStatus!  toStatus: ComplaintStatus!  note: String
  createdAt: ISO8601DateTime!
  changedBy: ComplaintActor               # null si el reclamo es anónimo
}
type ComplaintActor { name: String! }     # el administrador que gestionó; no es el autor
```

Todas las operaciones exigen sesión **y rol administrador**. Un residente recibe `FORBIDDEN` antes de que se busque el reclamo, aunque el ID sea inválido. Los campos `hidden*` y `resolvedAt` existen solo en los tipos administrativos; `complaints` y `complaint` no cambian y siguen excluyendo los reclamos ocultos para todos, administradores incluidos.

### Reglas

- **Comunidad.** Sale siempre del administrador autenticado; ningún argumento la elige. Un ID inexistente, mal formado o de otra comunidad produce el **mismo** `NOT_FOUND` y no escribe nada. Las reglas de rol y comunidad también se aplican en los métodos de dominio (`Complaint.change_status!`, `hide!` y `restore!`), no solo en GraphQL.
- **Estados.** Se permite cualquier transición entre los cuatro estados (resolver directamente, corregir o reabrir). El autor del cambio (`changed_by`) es el administrador autenticado, nunca un argumento. Cada cambio real crea un `StatusChange` con `from_status`, `to_status`, `changed_by` y `note`, y actualiza el reclamo en la misma transacción: si falla una escritura, se revierten ambas. Cambiar al estado actual devuelve éxito (`statusChange: null`) sin historial ni cambios de fechas.
- **`resolved_at`.** Al pasar a `RESOLVED` toma el instante del cambio (el mismo del historial). Al salir de `RESOLVED` se limpia. Las resoluciones anteriores siguen en el historial, que solo se agrega.
- **Nota.** Opcional; se recorta con `strip`, una nota vacía se guarda como `null` y el máximo es de 500 caracteres.
- **Ocultar.** `reason` es obligatorio, se recorta con `strip` y admite hasta 500 caracteres después de recortar. `hidden_at`, `hidden_by_id` y `hidden_reason` se guardan juntos; el modelo exige que estén los tres o ninguno. Ocultar conserva estado, apoyos y historial. Repetir la operación devuelve éxito y conserva motivo, actor, fecha y `updated_at` originales.
- **Restaurar.** Limpia los tres campos juntos. Restaurar un reclamo visible devuelve éxito sin cambios.
- **Reclamos ocultos.** Se puede cambiar su estado desde estas operaciones. Siguen fuera de listados, búsquedas, estadísticas, rankings y reporte hasta que se restauren.
- **Validación antes de la idempotencia.** Tras autenticar, autorizar y localizar el reclamo, se validan los argumentos: un motivo vacío o de más de 500 caracteres, o una nota de más de 500, produce `VALIDATION_ERROR` aunque la operación no fuera a cambiar nada. Con argumentos válidos, una operación repetida no escribe.
- **Contador de apoyos.** Estas operaciones nunca escriben `supports_count`.
- **Sin migraciones.** Usan las columnas existentes. Los campos `hidden_*` representan el ocultamiento vigente; la auditoría histórica de ocultamientos y restauraciones queda para un incremento posterior.

### Errores

HTTP 200, mensaje en español y `extensions.code` estable. Se suman a los de las secciones anteriores:

| Código | Cuándo ocurre |
|---|---|
| `UNAUTHENTICATED` | Falta una sesión válida |
| `FORBIDDEN` | Un residente usa una operación administrativa. Las mutaciones dicen «Solo los administradores pueden realizar esta acción.»; las consultas, «…pueden consultar esta información.» |
| `NOT_FOUND` | ID inexistente, mal formado o de otra comunidad (respuesta idéntica) |
| `VALIDATION_ERROR` | `{"reason": ["blank"]}`, `{"reason": ["too_long"]}` o `{"note": ["too_long"]}` |
| `INVALID_PAGINATION` | `first` o `last` negativos, o un cursor inválido |

### Anonimato

Si el reclamo es anónimo, `author`, `hiddenBy` y `changedBy` son `null` en **todas** las entradas administrativas (listado, detalle, historial y payloads, incluido `statusChange`) y para cualquier administrador, también cuando el actor es el propio autor promovido a administrador. Las identidades reales se conservan en la base de datos. `ComplaintActor` es un tipo distinto de `ComplaintAuthor` y solo tiene `name`: no hay `id`, email, rol ni unidad, y ningún tipo administrativo llega a `User` ni a los apoyos.

Esta protección cubre los **campos de identidad**. El texto libre (título, descripción, motivo de ocultamiento y notas) puede contener información escrita por las personas, y la API no lo analiza.

### Consultas administrativas

- `adminComplaints` incluye por defecto los reclamos visibles y los ocultos de la comunidad (`visibility: ALL`); `visibility: null` equivale a omitirlo. Filtros opcionales por `categoryId`, `status` y `visibility`. Usa el mismo orden (`created_at` y `id` descendentes), paginación y límites que `complaints`: 20 por defecto y 50 como máximo.
- `adminComplaint(id)` devuelve un reclamo visible u oculto con su historial en `statusHistory`: orden `created_at` y `id` ascendentes, 20 por defecto y 50 como máximo, con los mismos errores de paginación. El historial existe solo en el detalle, no en el listado.
- Ambas consultas precargan categoría, autor, quien ocultó y las personas del historial: el número de consultas SQL no crece con el tamaño de la página.

### Concurrencia

`hideComplaint`, `restoreComplaint` y `updateComplaintStatus` toman el mismo bloqueo de fila (`SELECT … FOR UPDATE`) que `supportComplaint`. Si un apoyo y un ocultamiento coinciden sobre un reclamo, gana el que confirma primero: si se completa el apoyo, se conserva; si se completa el ocultamiento, el apoyo recibe `NOT_FOUND` y no cambia nada. Los cambios de estado simultáneos quedan en cadena (`from_status` de cada cambio es el `to_status` del anterior).

### Logs

Las notas y los motivos son texto libre. Con las etiquetas de consulta activas, Rails escribe los valores dentro del SQL y `filter_parameters` no los alcanza: se comprobó en el log real que sin protección el `INSERT` de `status_changes` y el `UPDATE` de `complaints` mostraban el texto. Por eso esas dos escrituras se ejecutan dentro de `ApplicationRecord.without_sql_logging`, el mecanismo ya usado para los digests de las sesiones, que silencia el logger solo en ese hilo y durante ese bloque, y restaura el nivel aunque falle. Los parámetros HTTP (`query` y `variables`) se filtran con `filter_parameters`. Las pruebas comprueban la línea `Parameters`, el SQL capturado y la restauración del nivel.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, la base de desarrollo con los seeds y el servidor levantado (`bin/rails server`). Los ejemplos **crean dos reclamos temporales propios** con una residente de Torres del Sol y los gestionan como su administrador; el último bloque borra solo esos reclamos, su historial y sus apoyos, y cierra las sesiones. Se verificaron desde WSL ejecutando los bloques tal como están escritos, con `bin/rails server` y `bin/rails runner`. Esos comandos necesitan el bit ejecutable de `bin/rails`: en WSL es `-rwxr-xr-x` y Git lo registra como `100755`. Si desde Windows (`\\wsl.localhost`) Git for Windows muestra archivos de `bin/` y `.kamal/hooks/` como modificados solo por el modo (`100755 → 100644`), es un efecto de esa vista: usa Git desde WSL, donde no hay cambios. Define las variables y las funciones (`gql` recibe una operación, sus variables y, de forma opcional, un token distinto de `$PULSE_TOKEN`):

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD=demo-pulse-2026
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
dig_of() { ruby -rjson -e 'puts JSON.parse(STDIN.read).dig(*ARGV.map { |key| key.match?(/\A\d+\z/) ? key.to_i : key })' "$@"; }
SIGN_IN='mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }'
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"marcos.vidal@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | dig_of data signIn token)
PULSE_TOKEN_RESIDENT=$(gql "$SIGN_IN" "{\"email\":\"ana.morales@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | dig_of data signIn token)
export PULSE_TOKEN PULSE_TOKEN_RESIDENT   # el ejemplo en Ruby los lee del entorno
CATEGORY_ID=$(gql 'query { categories { id } }' | dig_of data categories 0 id)
ADMIN_FIELDS='id title status anonymous supportsCount resolvedAt hidden hiddenAt hiddenReason hiddenBy { name } author { name unit }'
```

**Crear los dos reclamos temporales** como residente (uno con nombre y otro anónimo):

```bash
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!, $anonymous: Boolean) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId, anonymous: $anonymous) { complaint { id } }
}'
export COMPLAINT_ID=$(gql "$CREATE" "{\"title\":\"Ejemplo README: filtración\",\"description\":\"Registro temporal de demostración\",\"categoryId\":\"$CATEGORY_ID\"}" "$PULSE_TOKEN_RESIDENT" | dig_of data createComplaint complaint id)
export ANONYMOUS_ID=$(gql "$CREATE" "{\"title\":\"Ejemplo README: aviso anónimo\",\"description\":\"Registro temporal de demostración\",\"categoryId\":\"$CATEGORY_ID\",\"anonymous\":true}" "$PULSE_TOKEN_RESIDENT" | dig_of data createComplaint complaint id)
echo "temporales: $COMPLAINT_ID $ANONYMOUS_ID"
```

**Cambiar el estado.** Resolver directamente fija `resolvedAt` y crea el historial; repetir el mismo estado devuelve `statusChange: null`; reabrir limpia `resolvedAt`:

```bash
STATUS='mutation($complaintId: ID!, $status: ComplaintStatus!, $note: String) {
  updateComplaintStatus(complaintId: $complaintId, status: $status, note: $note) {
    complaint { '"$ADMIN_FIELDS"' }
    statusChange { id fromStatus toStatus note createdAt changedBy { name } }
  }
}'
gql "$STATUS" "{\"complaintId\":\"$COMPLAINT_ID\",\"status\":\"RESOLVED\",\"note\":\"Reparado por el gasfíter\"}" | pretty
gql "$STATUS" "{\"complaintId\":\"$COMPLAINT_ID\",\"status\":\"RESOLVED\"}" | pretty
gql "$STATUS" "{\"complaintId\":\"$COMPLAINT_ID\",\"status\":\"IN_PROGRESS\",\"note\":\"La filtración reapareció\"}" | pretty
```

**Ocultar** (el reclamo desaparece del listado de la residente pero el administrador lo sigue viendo), **repetir** (conserva el motivo original) y **motivo inválido**:

```bash
HIDE='mutation($complaintId: ID!, $reason: String!) { hideComplaint(complaintId: $complaintId, reason: $reason) { complaint { '"$ADMIN_FIELDS"' } } }'
gql "$HIDE" "{\"complaintId\":\"$COMPLAINT_ID\",\"reason\":\"  Reclamo duplicado  \"}" | pretty
gql "$HIDE" "{\"complaintId\":\"$COMPLAINT_ID\",\"reason\":\"Otro motivo\"}" | dig_of data hideComplaint complaint hiddenReason
gql "$HIDE" "{\"complaintId\":\"$COMPLAINT_ID\",\"reason\":\"   \"}" | pretty

PUBLIC='query { complaints(first: 50) { nodes { id } } }'
echo -n "visible para la residente: "
gql "$PUBLIC" '{}' "$PULSE_TOKEN_RESIDENT" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "complaints", "nodes").any? { |n| n["id"] == ENV["COMPLAINT_ID"] }'
gql 'query { adminComplaints(visibility: HIDDEN, first: 50) { nodes { id title hiddenReason hiddenBy { name } } } }' '{}' | pretty
```

**Detalle con historial** (más antiguo primero, paginado) y **restaurar**:

```bash
gql 'query($id: ID!, $first: Int) { adminComplaint(id: $id) {
  id status resolvedAt hidden hiddenReason
  statusHistory(first: $first) { nodes { fromStatus toStatus note createdAt changedBy { name } } pageInfo { hasNextPage endCursor } }
} }' "{\"id\":\"$COMPLAINT_ID\",\"first\":10}" | pretty

gql 'mutation($complaintId: ID!) { restoreComplaint(complaintId: $complaintId) { complaint { id hidden hiddenAt hiddenReason hiddenBy { name } } } }' "{\"complaintId\":\"$COMPLAINT_ID\"}" | pretty
```

**Anonimato.** Aunque el administrador oculte el reclamo anónimo y cambie su estado, `author`, `hiddenBy` y `changedBy` son `null`:

```bash
gql "$HIDE" "{\"complaintId\":\"$ANONYMOUS_ID\",\"reason\":\"Prueba de anonimato\"}" | pretty
gql "$STATUS" "{\"complaintId\":\"$ANONYMOUS_ID\",\"status\":\"IN_REVIEW\",\"note\":\"Revisando\"}" | pretty
gql 'query($id: ID!) { adminComplaint(id: $id) { anonymous author { name } hiddenBy { name } statusHistory { nodes { changedBy { name } } } } }' "{\"id\":\"$ANONYMOUS_ID\"}" | pretty
```

**Errores.** Una residente recibe `FORBIDDEN`; un ID mal formado o inexistente, el mismo `NOT_FOUND`:

```bash
gql "$HIDE" "{\"complaintId\":\"$COMPLAINT_ID\",\"reason\":\"No debería\"}" "$PULSE_TOKEN_RESIDENT" | pretty
gql 'query($id: ID!) { adminComplaint(id: $id) { id } }' "{\"id\":\"${COMPLAINT_ID}abc\"}" | pretty
gql 'query($id: ID!) { adminComplaint(id: $id) { id } }' '{"id":"999999999"}' | pretty
```

**Ruby.** La misma consulta del detalle con `Net::HTTP`, sin `curl`:

```bash
ruby -rnet/http -rjson -e '
  uri = URI(ENV.fetch("PULSE_URL"))
  query = "query($id: ID!) { adminComplaint(id: $id) { id status hidden statusHistory(first: 10) { nodes { fromStatus toStatus note changedBy { name } } } } }"
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{ENV.fetch("PULSE_TOKEN")}")
  request.body = JSON.generate(query: query, variables: { id: ENV.fetch("COMPLAINT_ID") })
  response = Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  puts JSON.pretty_generate(JSON.parse(response.body))
'
```

**Limpieza.** Cierra las dos sesiones y borra solo los dos reclamos temporales con su historial y sus apoyos. Es un borrado manual pensado únicamente para la base de desarrollo; la aplicación nunca borra reclamos:

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN_RESIDENT" | pretty
COMPLAINT_IDS="$COMPLAINT_ID $ANONYMOUS_ID" bin/rails runner '
  ids = ENV["COMPLAINT_IDS"].split.map(&:to_i)
  puts "historial borrado: #{StatusChange.where(complaint_id: ids).delete_all}"
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: ids).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: ids).delete_all}"
'
unset PULSE_TOKEN PULSE_TOKEN_RESIDENT PULSE_PASSWORD COMPLAINT_ID ANONYMOUS_ID CATEGORY_ID COMPLAINT_IDS ADMIN_FIELDS
```

## Ayudas al redactar: categoría sugerida y reclamos similares

Dos consultas de **solo lectura** para quien está escribiendo un reclamo. No crean reclamos, apoyos, sesiones ni eventos de uso, y no cambian `createComplaint`: la categoría sigue siendo una elección explícita y nunca se asigna sola. **La persona decide** si usa la categoría sugerida y si apoya un reclamo existente en vez de crear uno nuevo. No usan IA ni servicios externos; funcionan con las palabras clave del catálogo y con la búsqueda de texto de PostgreSQL.

### Contrato

```graphql
suggestedCategory(text: String!): Category
similarComplaints(text: String!, first: Int, after: String, last: Int, before: String): ComplaintConnection!
```

- Requieren sesión y están disponibles para residentes y administradores. La autenticación se comprueba antes de validar el texto.
- `text` se normaliza siempre en este orden: se eliminan los bytes NUL, se aplica `strip`, se rechaza el resultado vacío y se comprueba el largo (máximo 2200 caracteres). Un texto de solo NUL y espacios es vacío.
- Errores `VALIDATION_ERROR` con `extensions.details`: `{"text": ["blank"]}` o `{"text": ["too_long"]}`. Como `suggestedCategory` admite `null`, GraphQL devuelve en ese caso `data: {"suggestedCategory": null}` junto con `errors`: revisa siempre `errors`.
- Un texto sin términos útiles (solo puntuación o palabras vacías como «el», «de», «la») no es un error: `suggestedCategory` devuelve `null` y `similarComplaints` una conexión vacía.

### Categoría sugerida

Compara el texto con las `keywords` guardadas en cada categoría del catálogo global (no se exponen por GraphQL ni existe otro catálogo).

- Ignora mayúsculas, tildes, signos y espacios repetidos. La letra `ñ` es distinta de `n`: «caneria» no coincide con «cañería».
- Coincide por palabra completa («aguacate» no coincide con «agua») y admite palabras clave de varias palabras («salón comunal» exige ambas palabras seguidas).
- Dos palabras son iguales si son idénticas o si una es la otra más `s` o `es`, con una base de al menos 3 letras: «ascensores» coincide con «ascensor» y «obra» con «obras». No hay más reglas lingüísticas: «luces» **no** coincide con «luz» (`luz` + `es` sería «luzes»).
- Cada palabra clave distinta cuenta una vez, aunque el texto la repita. Se sugiere solo la categoría con más coincidencias. Sin coincidencias o con empate entre las mejores, devuelve `null`; «Otros» nunca es la respuesta por defecto.

Limitaciones: las palabras clave son genéricas y pueden dar un falso positivo (en «Mi agua no tiene acceso a la luz del portón» gana «Seguridad» por «acceso» y «portón»); no entiende el significado, solo encuentra palabras.

### Reclamos similares

Busca entre los reclamos **visibles de tu comunidad** (la comunidad sale siempre del usuario autenticado; los ocultos se excluyen también para administradores; se incluyen los cuatro estados, porque un reclamo resuelto puede seguir siendo relevante). Devuelve `ComplaintType`, con el mismo anonimato de siempre: el autor y la unidad de un reclamo anónimo no aparecen para nadie. No se exponen apoyantes, palabras clave ni datos internos de la búsqueda.

- El vector `complaints.search_vector` es una **columna generada** de PostgreSQL: se calcula con la configuración explícita `pg_catalog.spanish`, el título pesa más (A) que la descripción (B) y la base lo mantiene al insertar o modificar el título o la descripción, incluso con `update_all`, `insert_all`, SQL directo y seeds. Tiene un índice GIN. Es independiente de `default_text_search_config`.
- El texto se reduce a sus raíces (stems) en español. Basta **compartir una raíz** con el reclamo: no se exige que coincidan todas las palabras. El orden es relevancia descendente (`ts_rank_cd`), luego `created_at` descendente y `id` descendente.
- Se consideran como máximo los **100 reclamos más relevantes**. Los cursores `first`/`after`/`last`/`before` solo recorren ese conjunto y `pageInfo` no anuncia nada fuera de él. Página predeterminada de 5 y máximo de 20; la validación de paginación es la de los demás listados (`INVALID_PAGINATION`).
- Los cursores son posiciones: si el resultado cambia entre dos peticiones, la página siguiente puede repetir o saltar elementos.

Comportamiento real de la configuración española, comprobado en PostgreSQL:

| Texto buscado | Efecto |
|---|---|
| «apagon» / «APAGÓN» | Coincide con «apagón»: las tildes se pliegan. No hace falta la extensión `unaccent`. |
| «ascensores», «ruidos», «goteras» | Coincide con el singular: el stemming reconoce muchas variantes de género y número. |
| «caneria» | **No** coincide con «cañería»: la `ñ` no se pliega. |
| «se filtra agua» frente a «fuga de agua» | Solo coincide por «agua»: sin equivalencia semántica ni sinónimos. |
| «ruido» frente a «ruidoso» / «ruidosas» | Con el diccionario actual «ruidosas» coincide con «ruido» y «ruidoso» no: las variantes de palabra no están garantizadas. |
| «luz fundda» (error de tipeo) | No hay tolerancia a errores tipográficos. |

**Coincidencia textual, no comprensión semántica.** Ambas ayudas encuentran palabras (o sus raíces), no ideas. Un reclamo con otras palabras puede no aparecer, y uno que comparte una palabra común puede aparecer sin ser realmente igual. Por eso solo orientan; mira los resultados antes de decidir.

### Privacidad y logs

El texto consultado es texto libre. En el log HTTP, `filter_parameters` oculta `query` y `variables`. En el SQL (nivel debug) las consultas que contienen el texto se ejecutan dentro de `ApplicationRecord.without_sql_logging`, y la consulta paginada solo contiene identificadores numéricos; `suggestedCategory` no envía el texto a SQL. No se silencia el logger globalmente. Las pruebas comprueban que ni el texto ni sus raíces aparecen en el log.

### Migración

La columna generada llega con la migración `20261117120001`. Al aplicarla, PostgreSQL recalcula las filas existentes sin modificar `updated_at` ni otros datos (reescribe la tabla y toma un bloqueo exclusivo breve). Se aplica con `bin/rails db:migrate`; no requiere `SUPERUSER`. Revertirla restaura la columna `tsvector` anterior (vacía) con su índice GIN.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, el servidor levantado (`bin/rails server`) y la base con los seeds y la migración aplicada. Los ejemplos **crean un reclamo y un apoyo**; el último bloque borra solo eso.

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
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"ana.morales@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
PULSE_TOKEN_2=$(gql "$SIGN_IN" "{\"email\":\"bruno.salazar@demo.example\",\"password\":\"$PULSE_PASSWORD\"}" | token_of)
```

**Categoría sugerida.** La primera es una coincidencia clara, la segunda empata («ascensor» y «ruido» suman uno cada una) y la tercera no tiene palabras útiles:

```bash
SUGGEST='query($text: String!) { suggestedCategory(text: $text) { id name slug } }'
gql "$SUGGEST" '{"text":"Se cortó la LUZ y el tablero huele a quemado"}' | pretty
gql "$SUGGEST" '{"text":"Ruido en el ascensor"}' | pretty
gql "$SUGGEST" '{"text":"!!! ???"}' | pretty
CATEGORY_ID=$(gql "$SUGGEST" '{"text":"Se cortó la luz en el pasillo"}' | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "suggestedCategory", "id")')
```

**Reclamos similares** mientras Ana redacta (los 3 más relevantes de su comunidad):

```bash
SIMILAR='query($text: String!, $first: Int, $after: String) {
  similarComplaints(text: $text, first: $first, after: $after) {
    nodes { id title status anonymous supportsCount author { name unit } }
    pageInfo { hasNextPage endCursor }
  }
}'
gql "$SIMILAR" '{"text":"Se cortó la luz en el pasillo","first":3}' | pretty
gql "$SIMILAR" '{"text":"Se cortó la luz en el pasillo","first":3}' \
  | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "similarComplaints", "pageInfo", "hasNextPage")'
```

Ana decide que su caso es nuevo y lo crea con la categoría que eligió (aquí, la sugerida). Después Bruno busca algo parecido y **decide apoyar** ese reclamo en vez de crear otro:

```bash
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId) { complaint { id title supportsCount } }
}'
RESPONSE=$(gql "$CREATE" "{\"title\":\"Lámpara quemada junto al buzón\",\"description\":\"El pasillo del piso 2 queda a oscuras\",\"categoryId\":\"$CATEGORY_ID\"}")
echo "$RESPONSE" | pretty
COMPLAINT_ID=$(echo "$RESPONSE" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "createComplaint", "complaint", "id")')

gql "$SIMILAR" '{"text":"lámpara quemada en el pasillo","first":3}' "$PULSE_TOKEN_2" | pretty
SUPPORT='mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id supportsCount } } }'
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$PULSE_TOKEN_2" | pretty
```

**Errores de validación** (texto vacío o con solo espacios, y texto demasiado largo):

```bash
gql "$SIMILAR" '{"text":"   "}' | pretty
gql "$SIMILAR" "{\"text\":\"$(ruby -e 'print "a" * 2201')\"}" | pretty
```

**Ruby** (sin `curl`), con `Net::HTTP`; `PULSE_TOKEN` se pasa explícitamente porque no está exportado:

```bash
PULSE_TOKEN="$PULSE_TOKEN" ruby -rnet/http -rjson -ruri -e '
  uri = URI(ENV.fetch("PULSE_URL"))
  query = "query($text: String!) { similarComplaints(text: $text, first: 3) { nodes { id title status } } }"
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{ENV.fetch("PULSE_TOKEN")}")
  request.body = JSON.generate(query: query, variables: { text: "Fuga de agua en el estacionamiento" })
  response = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(request) }
  puts JSON.pretty_generate(JSON.parse(response.body))
'
```

**Limpieza.** Cierra las dos sesiones y borra solo el reclamo creado arriba con su apoyo. Es un borrado manual pensado únicamente para la base de desarrollo; la aplicación nunca borra reclamos:

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN_2" | pretty
COMPLAINT_IDS="$COMPLAINT_ID" bin/rails runner '
  ids = ENV["COMPLAINT_IDS"].split.map(&:to_i)
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: ids).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: ids).delete_all}"
'
unset PULSE_TOKEN PULSE_TOKEN_2 PULSE_PASSWORD COMPLAINT_ID CATEGORY_ID COMPLAINT_IDS RESPONSE SUGGEST SIMILAR CREATE SUPPORT
```

## Moderación de reclamos: filtro de lenguaje y límite diario

`createComplaint` (solo residentes; un administrador sigue recibiendo `FORBIDDEN`) añade dos controles. Sin ellos el contrato no cambia.

### Orden de las comprobaciones

1. Sesión válida (`UNAUTHENTICATED`) y rol residente (`FORBIDDEN`).
2. Tipos de los argumentos y categoría existente (`VALIDATION_ERROR` sobre `categoryId`).
3. Texto válido: título y descripción no vacíos y dentro de su largo (`VALIDATION_ERROR` sobre `title` o `description`).
4. Sanción temporal vigente: `USER_SANCTIONED` (ver [Sanciones temporales](#sanciones-temporales)).
5. Límite diario: `DAILY_LIMIT_REACHED`.
6. Filtro de lenguaje: `INAPPROPRIATE_LANGUAGE`.
7. Se crean el reclamo y el primer apoyo.

Solo las solicitudes que llegan al paso 6 pueden registrar un incidente: un texto inválido, una categoría inexistente, un fallo de autenticación, un administrador, una sanción vigente o un cupo agotado nunca lo hacen.

### Filtro de lenguaje

Rechaza el reclamo si el título o la descripción contienen una expresión de la lista `config/moderation/offensive_terms.yml` (35 formas, pequeña y revisable; los cambios exigen reiniciar la aplicación).

- Ignora mayúsculas, tildes, signos y espacios repetidos (la `ñ` es otra letra), comparando palabras completas: «idiotez» no coincide con «idiota». Las expresiones de varias palabras («hijo de puta») deben aparecer seguidas dentro del mismo campo.
- No aplica la regla de plurales de las categorías: cada forma que se necesita (género y número) está escrita en la lista, de modo que lo que se bloquea es explícito y revisable.
- La lista es conservadora a propósito: solo insultos dirigidos a personas, sin palabras de uso cotidiano (por ejemplo «perra», «basura» o «maldito» no están).

**Qué no hace.** El filtro detecta expresiones de una lista; **no detecta intención, sarcasmo ni amenazas**, ni formas disfrazadas («i d i o t a», «idi0ta», «idiotaaa») ni insultos que no estén listados. Tampoco distingue una cita o una denuncia de un insulto: un reclamo legítimo como «el vecino me llamó idiota» **se rechaza**. Por eso se guarda el texto rechazado, para revisar falsos positivos. `suggestedCategory` y `similarComplaints` no usan el filtro ni registran incidentes.

**Respuesta.** `INAPPROPRIATE_LANGUAGE` con el formato de errores de siempre. `extensions.details` indica los campos (`{"description": ["inappropriate_language"]}`), nunca la expresión detectada ni el texto, de modo que se puede corregir sin repetir contenido ofensivo.

**Incidente.** Cada ejecución rechazada registra un único incidente en `moderation_incidents` (aunque coincidan varias expresiones o ambos campos): comunidad y usuario del autor, `context` (`complaint_title`, `complaint_description` o `complaint_title_and_description`), las expresiones de la lista que coincidieron y el texto de los campos que activaron el filtro. No se vincula a ningún reclamo ni se guarda si el intento era anónimo, y no se crean reclamo, apoyo, historial ni eventos de uso. No hay consultas ni tipos GraphQL de incidentes.

**Persistencia.** El incidente se escribe en la misma transacción que decide el rechazo, esa transacción se confirma y solo entonces se responde `INAPPROPRIATE_LANGUAGE`: nunca se pierde por un rollback y no hay escrituras parciales. Si no se puede guardar el incidente, no se publica nada y la respuesta es un error interno genérico (no `INAPPROPRIATE_LANGUAGE`).

### Límite diario

Cada residente puede crear **3 reclamos por día calendario en America/Santiago** (constante `Complaint::DAILY_LIMIT`). Se cuentan todos los reclamos creados por el usuario ese día, también los ocultos, resueltos y anónimos. Un intento rechazado (filtro, validación) no consume cupo. No se limitan las lecturas, los apoyos ni la gestión administrativa.

- El día se calcula con fechas de Santiago (`ReportPeriod`), sin asumir 24 horas: el 6 de septiembre de 2026 dura 23 horas y el 4 de abril de 2026, 25.
- La solicitud bloquea la fila del usuario (`FOR NO KEY UPDATE`) y lee la hora **después** de obtener el bloqueo, así una espera que cruce la medianoche usa el día nuevo. Las solicitudes concurrentes del mismo usuario se serializan y nunca superan el cupo; las de otros usuarios no se bloquean. El bloqueo no choca con apoyos ni con la gestión del administrador.
- Error `DAILY_LIMIT_REACHED`: «Alcanzaste el límite de 3 reclamos por día. Podrás publicar de nuevo mañana.» con `extensions.details` `{"limit": 3, "resetsAt": "<inicio del día siguiente en Santiago>"}`.

### Privacidad, logs y retención

- El texto rechazado no aparece en la respuesta ni en los logs: `query` y `variables` se filtran en el log HTTP y el INSERT del incidente se ejecuta dentro de `ApplicationRecord.without_sql_logging`. Si ese INSERT falla, el error de la base (cuyo mensaje incluye la fila con el texto) se descarta: se registra solo su clase y se lanza un error genérico sin causa. Las pruebas lo comprueban en la respuesta, el log SQL, el log de la excepción y su cadena de causas, con una restricción que solo existe dentro de la prueba y se revierte con ella.
- **El texto de los reclamos aceptados no está protegido en el log SQL** (en desarrollo y test el `INSERT` del reclamo lo muestra): es contenido público para la comunidad y no se silencia.
- **Retención:** a los 30 días se elimina el texto rechazado (`content`) y se conservan las filas con comunidad, usuario, contexto, expresiones y fecha para los incrementos siguientes. La tarea es explícita, idempotente y se ejecuta a mano:

  ```bash
  bin/rails moderation:purge_rejected_content
  ```

  Actúa sobre **todos** los incidentes de la base que tengan 30 días o más. **Que exista la tarea no significa que esté programada:** nada la ejecuta automáticamente (no hay planificador en el proyecto); alguien debe lanzarla periódicamente.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, el servidor levantado (`bin/rails server`) y la base de desarrollo con los seeds. Crean datos **temporales propios** (una comunidad y un residente con contraseña aleatoria que nunca se imprime) y el último bloque borra solo eso. Usa las funciones `pretty` y `gql` de la sección de reclamos.

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD="$(ruby -rsecurerandom -e 'puts SecureRandom.hex(12)')"
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
errors_of() { ruby -rjson -e 'puts JSON.parse(STDIN.read).fetch("errors", []).map { |e| e.dig("extensions", "code") }.inspect'; }
read -r BUILDING_ID USER_ID < <(bin/rails runner '
  building = Building.create!(name: "Moderación demo (temporal)")
  user = User.create!(building: building, name: "Residente temporal", email: "moderacion.demo@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  puts [ building.id, user.id ].join(" ")
')
SIGN_IN='mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }'
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"moderacion.demo@temporal.example\",\"password\":\"$PULSE_PASSWORD\"}" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")')
CATEGORY_ID=$(gql 'query { categories { id } }' | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "categories", 0, "id")')
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId) { complaint { id title supportsCount } }
}'
```

**Reclamo válido** (1 de 3 del día):

```bash
gql "$CREATE" "{\"title\":\"Lámpara quemada\",\"description\":\"El pasillo del piso 2 queda a oscuras\",\"categoryId\":\"$CATEGORY_ID\"}" | pretty
```

**Texto rechazado.** La respuesta indica el campo y el código, no la expresión; no crea reclamo ni consume cupo. El `extensions` completo se muestra tal cual:

```bash
gql "$CREATE" "{\"title\":\"Aviso\",\"description\":\"El vecino es un idiota\",\"categoryId\":\"$CATEGORY_ID\"}" | pretty
```

**Límite diario.** Dos reclamos más completan los 3 del día (el rechazo anterior no contó) y el cuarto se rechaza:

```bash
for n in 2 3; do
  gql "$CREATE" "{\"title\":\"Reclamo $n\",\"description\":\"Detalle $n\",\"categoryId\":\"$CATEGORY_ID\"}" | errors_of
done
gql "$CREATE" "{\"title\":\"Reclamo 4\",\"description\":\"Detalle 4\",\"categoryId\":\"$CATEGORY_ID\"}" | pretty
```

**Ruby** (sin `curl`): el mismo rechazo con `Net::HTTP`. Con el cupo agotado el cupo gana al filtro (`DAILY_LIMIT_REACHED`, sin incidente), así que se ve el código que corresponda:

```bash
PULSE_TOKEN="$PULSE_TOKEN" CATEGORY_ID="$CATEGORY_ID" ruby -rnet/http -rjson -ruri -e '
  uri = URI(ENV.fetch("PULSE_URL"))
  query = "mutation($title: String!, $description: String!, $categoryId: ID!) { createComplaint(title: $title, description: $description, categoryId: $categoryId) { complaint { id } } }"
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{ENV.fetch("PULSE_TOKEN")}")
  request.body = JSON.generate(query: query, variables: { title: "Aviso", description: "El vecino es un idiota", categoryId: ENV.fetch("CATEGORY_ID") })
  response = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(request) }
  puts JSON.parse(response.body).fetch("errors").map { |error| error.dig("extensions", "code") }.inspect
'
```

**Incidentes del usuario temporal** (solo contexto y expresiones; el texto no se imprime):

```bash
USER_ID="$USER_ID" bin/rails runner '
  ModerationIncident.where(user_id: ENV.fetch("USER_ID")).order(:id).each do |incident|
    puts "#{incident.context} #{incident.flagged_terms.inspect} texto=#{incident.content.present? ? "guardado" : "vacío"}"
  end
'
```

**Limpieza.** Cierra la sesión y borra solo los registros temporales de arriba (incidentes, apoyos, reclamos, sesiones, usuario y comunidad). Es un borrado manual pensado únicamente para la base de desarrollo:

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
USER_ID="$USER_ID" BUILDING_ID="$BUILDING_ID" bin/rails runner '
  user = User.find(ENV.fetch("USER_ID"))
  raise "no es el usuario temporal" unless user.email == "moderacion.demo@temporal.example"
  ids = Complaint.where(user_id: user.id).pluck(:id)
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: ids).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: ids).delete_all}"
  puts "incidentes borrados: #{ModerationIncident.where(user_id: user.id).delete_all}"
  puts "sesiones borradas: #{AuthToken.where(user_id: user.id).delete_all}"
  user.delete
  Building.find(ENV.fetch("BUILDING_ID")).delete
'
unset PULSE_TOKEN PULSE_PASSWORD BUILDING_ID USER_ID CATEGORY_ID CREATE SIGN_IN
```

**Retención en una base temporal dedicada.** La tarea actúa sobre toda la base, así que esta demostración **no usa la base de desarrollo**: crea y borra una base propia (`community_pulse_retention_demo`) y comprueba su nombre antes de borrarla.

```bash
export DATABASE_URL=postgresql:///community_pulse_retention_demo RAILS_ENV=test
bin/rails db:create db:schema:load
bin/rails runner '
  puts "base: #{ActiveRecord::Base.connection_db_config.database}"
  building = Building.create!(name: "Retención demo")
  user = User.create!(building: building, name: "Residente", email: "retencion@temporal.example", password: SecureRandom.hex(12))
  [ [ 31, "viejo" ], [ 30, "pasado el corte" ], [ 29, "reciente" ] ].each do |days, label|
    time = days.days.ago - 1.minute
    ModerationIncident.create!(building: building, user: user, context: "complaint_description", flagged_terms: [ "idiota" ], content: "texto #{label}", created_at: time, updated_at: time)
  end
'
bin/rails moderation:purge_rejected_content
bin/rails moderation:purge_rejected_content   # repetirla no cambia nada
bin/rails runner '
  ModerationIncident.order(:id).each { |incident| puts "#{incident.created_at.to_date} #{incident.flagged_terms.inspect} texto=#{incident.content.inspect}" }
'
bin/rails runner 'puts "se borrará: #{ActiveRecord::Base.connection_db_config.database}"'
bin/rails db:drop
unset DATABASE_URL RAILS_ENV
```

## Sanciones temporales

Tres rechazos del filtro de lenguaje en una ventana móvil de siete días activan una sanción automática. No hay multas, servicios externos ni tareas programadas, y tampoco gestión manual de sanciones, apelaciones ni notificaciones.

### Reglas

- **Qué cuenta.** Solo los incidentes del flujo de publicación (`complaint_title`, `complaint_description` y `complaint_title_and_description`). Cada ejecución rechazada es un incidente (ver «Incidente» más arriba).
- **Ventana de 168 horas exactas.** Un incidente cuenta si `created_at > ahora − 168 h`: el borde inferior es exclusivo y uno de exactamente 168 h ya no cuenta. Son horas, no una semana de calendario, así que el cambio de hora de Santiago no la mueve.
- **Tercer rechazo.** Registra su incidente y crea la sanción en la **misma transacción**, con una sola lectura de reloj: `starts_at` es el `created_at` de ese incidente.
- **Duración.** 72 horas la primera sanción y 120 horas las siguientes (también exactas). La reincidencia es tener una sanción automática anterior **que no se levantó**; el antecedente no caduca en el MVP.
- **Vigencia.** La sanción bloquea mientras `starts_at <= ahora < fin efectivo`, donde el fin efectivo es el menor entre `ends_at` y `lifted_at` (si existe). Expira por comparación temporal: no hay tarea que la cierre. No existe una operación para levantarla; la columna `lifted_at` solo se respeta si alguien la completa.
- **Bloqueada, no extendida.** Con una sanción vigente `createComplaint` y `supportComplaint` responden `USER_SANCTIONED` antes de mirar el texto: no crean incidentes, no extienden ni duplican la sanción. Un reintento nunca añade nada.
- **Incidentes no reutilizados.** Tras una sanción solo cuentan los incidentes con `created_at` **posterior a su `starts_at`** y **no anterior a su fin efectivo**. Como el incidente que la activó tiene `created_at = starts_at`, queda excluido aunque otros incidentes compartan el mismo instante. Un incidente en el instante exacto de la expiración (o del levantamiento) sí cuenta como nuevo. Levantar una sanción no recupera incidentes viejos, y tampoco cuenta como antecedente para alargar la siguiente (72 h).
- **Sin retroactividad.** Nada se evalúa al desplegar, al consultar ni en los seeds: solo al registrar un incidente nuevo. Los incidentes anteriores a este incremento que sigan dentro de la ventana sí cuentan en esa evaluación.
- **Retención.** Limpiar `content` (30 días) no cambia el cálculo: usa `created_at`, el contexto y el usuario.

### Qué sigue disponible durante la sanción

Consultar (`me`, `categories`, `complaints`, `complaint`, `suggestedCategory`, `similarComplaints`), iniciar sesión (`signIn`) y cerrar sesión (`signOut`). Los apoyos y reclamos anteriores se conservan. Quedan bloqueados `createComplaint` y `supportComplaint`. Un administrador sigue sin poder usar esas dos operaciones (`FORBIDDEN`) y gestiona los reclamos con normalidad.

### Contrato

- **`USER_SANCTIONED`**, también para un apoyo repetido durante el bloqueo (la sanción tiene prioridad sobre la idempotencia y no se escribe nada). `extensions.details.endsAt` es ISO 8601 con la zona explícita de Santiago. El mensaje indica la fecha legible:

  ```json
  {
    "message": "Tu cuenta tiene una sanción temporal hasta el 20 de noviembre de 2026, 12:00 (hora de Santiago). Puedes consultar reclamos, pero no crear ni apoyar reclamos hasta entonces.",
    "extensions": { "code": "USER_SANCTIONED", "details": { "endsAt": "2026-11-20T12:00:00-03:00" } }
  }
  ```

- **El tercer rechazo** conserva `INAPPROPRIATE_LANGUAGE` y su `details`, y añade `extensions.sanction.endsAt` y una frase en el mensaje («Como alcanzaste 3 intentos en 7 días, no podrás crear ni apoyar reclamos hasta el …»). Los dos primeros rechazos no cambian.
- **`activeSanction`** en `User`, solo con la identidad propia: `me` (la sesión de la petición) y `signIn.user` (la cuenta que acaba de iniciar sesión, aunque esa petición no lleve `Authorization`). Es `null` sin sanción vigente. Expone solo `startsAt` y `endsAt`: no hay incidentes, expresiones, texto ni sanciones de otras personas, y los incidentes siguen sin enlace con los reclamos publicados (incluidos los anónimos). `signIn` no autentica los demás campos de su operación.

### Orden y reclamos que no existen

`supportComplaint`: sesión, rol, `id` bien formado (un `id` mal formado sigue siendo `NOT_FOUND` sin consultar datos), sanción y, solo entonces, la búsqueda del reclamo. Un usuario sancionado recibe siempre `USER_SANCTIONED`, exista o no el reclamo, esté oculto o sea de otra comunidad, de modo que la respuesta nunca revela su existencia. Sin sanción, esos casos siguen siendo `NOT_FOUND`.

### Transacciones y concurrencia

Orden único de bloqueos: **1)** la fila del usuario (`FOR NO KEY UPDATE`) y **2)** la fila del reclamo (`FOR UPDATE`). `createComplaint` solo toma el 1; `supportComplaint` toma el 1 y luego el 2; ocultar, restaurar y cambiar el estado solo toman el 2, así que no hay ciclos. La hora se lee **después** del bloqueo y la sanción se consulta sin caché dentro de él. Por eso un apoyo que termina antes de que se confirme la sanción se conserva, y uno que obtiene el bloqueo después se rechaza. Rechazos concurrentes del mismo usuario se serializan y crean una sola sanción; los demás reciben `USER_SANCTIONED` sin registrar incidente. Si crear la sanción falla, la transacción se revierte completa, incluido el incidente nuevo, con un error genérico sin causa (la clase del error de la base es lo único que se registra). `supports_count` y la idempotencia no cambian.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, el servidor levantado (`bin/rails server`) y la base de desarrollo con los seeds. Crean datos **temporales propios** (una comunidad con dos residentes y un reclamo) y el último bloque borra solo eso. Usa las funciones `pretty`, `gql` y `errors_of` de la sección de moderación.

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD="$(ruby -rsecurerandom -e 'puts SecureRandom.hex(12)')"
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
errors_of() { ruby -rjson -e 'puts JSON.parse(STDIN.read).fetch("errors", []).map { |e| e.dig("extensions", "code") }.inspect'; }
read -r BUILDING_ID USER_ID COMPLAINT_ID < <(bin/rails runner '
  building = Building.create!(name: "Sanciones demo (temporal)")
  user = User.create!(building: building, name: "Residente sancionable", email: "sancion.demo@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  owner = User.create!(building: building, name: "Vecina temporal", email: "vecina.sancion@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  complaint = Complaint.open_for!(author: owner, category: Category.first, title: "Ascensor detenido", description: "El ascensor B no funciona desde la mañana")
  puts [ building.id, user.id, complaint.id ].join(" ")
')
SIGN_IN='mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }'
PULSE_TOKEN=$(gql "$SIGN_IN" "{\"email\":\"sancion.demo@temporal.example\",\"password\":\"$PULSE_PASSWORD\"}" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")')
CATEGORY_ID=$(gql 'query { categories { id } }' | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "categories", 0, "id")')
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId) { complaint { id } }
}'
SUPPORT='mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id supportsCount } } }'
OFFENSIVE="{\"title\":\"Aviso\",\"description\":\"El vecino es un idiota\",\"categoryId\":\"$CATEGORY_ID\"}"
```

**Advertencias.** Los dos primeros rechazos solo informan `INAPPROPRIATE_LANGUAGE`:

```bash
for n in 1 2; do gql "$CREATE" "$OFFENSIVE" | errors_of; done
```

**Tercer rechazo.** Mantiene `INAPPROPRIATE_LANGUAGE` e informa la sanción en `extensions.sanction.endsAt`:

```bash
gql "$CREATE" "$OFFENSIVE" | pretty
```

**Sanción activa**, vista por el propio usuario, y **lectura permitida** (el reclamo del vecino se consulta con normalidad):

```bash
gql 'query { me { name activeSanction { startsAt endsAt } } }' | pretty
gql 'query($id: ID!) { complaint(id: $id) { title supportsCount } }' "{\"id\":\"$COMPLAINT_ID\"}" | pretty
```

**Publicar y apoyar quedan rechazados** con `USER_SANCTIONED` (el texto limpio también):

```bash
gql "$CREATE" "{\"title\":\"Aviso\",\"description\":\"Detalle limpio\",\"categoryId\":\"$CATEGORY_ID\"}" | pretty
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" | pretty
```

**Iniciar sesión sigue permitido** y, sin cabecera `Authorization`, devuelve la sanción propia:

```bash
ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: { email: "sancion.demo@temporal.example", password: ENV.fetch("PULSE_PASSWORD") })' \
  'mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { user { activeSanction { endsAt } } } }' \
  | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' --data @- | pretty
```

**Ruby** (sin `curl`): el apoyo rechazado con `Net::HTTP`:

```bash
PULSE_TOKEN="$PULSE_TOKEN" COMPLAINT_ID="$COMPLAINT_ID" ruby -rnet/http -rjson -ruri -e '
  uri = URI(ENV.fetch("PULSE_URL"))
  query = "mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id } } }"
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{ENV.fetch("PULSE_TOKEN")}")
  request.body = JSON.generate(query: query, variables: { complaintId: ENV.fetch("COMPLAINT_ID") })
  response = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(request) }
  puts JSON.parse(response.body).fetch("errors").map { |error| error.dig("extensions", "code") }.inspect
'
```

**Datos creados.** Solo contexto y fechas (el texto rechazado no se imprime):

```bash
USER_ID="$USER_ID" bin/rails runner '
  puts "incidentes: #{ModerationIncident.where(user_id: ENV.fetch("USER_ID")).count}"
  UserSanction.where(user_id: ENV.fetch("USER_ID")).each { |s| puts "sanción #{s.reason} #{s.starts_at.iso8601} -> #{s.ends_at.iso8601} (#{((s.ends_at - s.starts_at) / 3600).to_i} h)" }
'
```

**Limpieza.** Cierra la sesión y borra solo lo temporal de arriba (solo para la base de desarrollo):

```bash
gql 'mutation { signOut { success } }' '{}' "$PULSE_TOKEN" | pretty
USER_ID="$USER_ID" BUILDING_ID="$BUILDING_ID" bin/rails runner '
  building = Building.find(ENV.fetch("BUILDING_ID"))
  raise "no es la comunidad temporal" unless building.name == "Sanciones demo (temporal)"
  user_ids = User.where(building_id: building.id).pluck(:id)
  ids = Complaint.where(building_id: building.id).pluck(:id)
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: ids).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: ids).delete_all}"
  puts "incidentes borrados: #{ModerationIncident.where(user_id: user_ids).delete_all}"
  puts "sanciones borradas: #{UserSanction.where(user_id: user_ids).delete_all}"
  puts "sesiones borradas: #{AuthToken.where(user_id: user_ids).delete_all}"
  User.where(id: user_ids).delete_all
  building.delete
'
unset PULSE_TOKEN PULSE_PASSWORD BUILDING_ID USER_ID COMPLAINT_ID CATEGORY_ID CREATE SUPPORT SIGN_IN OFFENSIVE
```

**El paso del tiempo, en una base temporal dedicada.** No se cambia el reloj del sistema ni las fechas de datos existentes: la demostración crea y borra su propia base (`community_pulse_sanction_demo`), usa `travel_to` solo dentro del proceso de `bin/rails runner` y comprueba el nombre de la base antes de borrarla.

```bash
export DATABASE_URL=postgresql:///community_pulse_sanction_demo RAILS_ENV=test
bin/rails db:create db:schema:load
bin/rails runner '
  require "active_support/testing/time_helpers"
  include ActiveSupport::Testing::TimeHelpers
  puts "base: #{ActiveRecord::Base.connection_db_config.database}"
  category = Category.create!(name: "Demo", slug: "demo")
  building = Building.create!(name: "Sanciones tiempo demo")
  user = User.create!(building: building, name: "Residente", email: "tiempo@temporal.example", password: SecureRandom.hex(12))
  reject = lambda do
    Complaint.open_for!(author: user, category: category, title: "Aviso", description: "El vecino es un idiota")
  rescue Complaint::LanguageRejectedError, UserSanction::ActiveError => error
    "#{error.class.name.demodulize} sanción_hasta=#{(error.try(:sanction_ends_at) || error.try(:ends_at))&.iso8601}"
  end
  travel_to Time.utc(2026, 11, 17, 15) do
    3.times { puts reject.call }
    puts "durante la sanción: #{reject.call}"
  end
  sanction = UserSanction.sole
  travel_to(sanction.ends_at - 1.second) { puts "un segundo antes del fin: #{reject.call}" }
  travel_to(sanction.ends_at) { 3.times { puts "en el fin exacto: #{reject.call}" } }
  puts UserSanction.order(:id).map { |s| "#{((s.ends_at - s.starts_at) / 3600).to_i} h" }.inspect
'
bin/rails runner 'puts "se borrará: #{ActiveRecord::Base.connection_db_config.database}"'
bin/rails db:drop
unset DATABASE_URL RAILS_ENV
```

## Métricas de uso y adopción

`usageStats` entrega agregados de **participación exitosa** para el futuro panel: cuántas publicaciones y apoyos nuevos hubo, cuántos residentes participaron y cómo evoluciona por semana. Solo administradores, siempre de su propia comunidad. No hay frontend, seguimiento de navegación ni un sistema genérico de analítica.

### Eventos

La tabla `usage_events` guarda dos eventos, escritos únicamente con `UsageEvent.record!` (sin callbacks, sin metadata, sin ninguna referencia al reclamo):

| `event_type` | Se registra cuando |
|---|---|
| `complaint_created` | `createComplaint` termina con éxito (anónimo o no) |
| `complaint_supported` | `supportComplaint` agrega un apoyo **nuevo** |

No generan eventos: el apoyo inicial del autor (ya lo representa `complaint_created`), repetir un apoyo, los rechazos (moderación, cupo diario, sanción, validación, rol, reclamo inexistente u oculto), los cambios de estado (la historia ya está en `status_changes`), ocultar y restaurar, las consultas, `signIn` y `signOut`. Los seeds y los helpers de prueba escriben reclamos directamente y no registran eventos. **No se reconstruyó historia**: la medición empieza con el primer evento real.

**Reintentos.** Un apoyo repetido es idempotente y genera un solo evento. `createComplaint` **no es idempotente** (no hay claves de idempotencia): si se crean dos reclamos, corresponden dos eventos.

**Atomicidad.** El evento se escribe dentro de la transacción de la acción. Si falla, se revierten el reclamo, el apoyo y el contador, y la respuesta es un error interno genérico (nunca `VALIDATION_ERROR`). Coste aceptado para el MVP: un fallo de esa tabla impide publicar y apoyar, a cambio de que ninguna acción exitosa quede sin medir ni haya eventos sin acción; no hay colas. El orden de bloqueos no cambia (usuario, luego reclamo). `supportComplaint` lee la hora una sola vez, **después de ambos bloqueos**, para la sanción y para el evento; `createComplaint` la lee después del bloqueo del usuario y le asigna esa misma hora al reclamo.

### Alcance del anonimato y del tiempo

- **`created_at` y `updated_at` de estos eventos no son el instante de escritura: son el inicio del día en America/Santiago** en que ocurrió la acción (los mismos instantes que usa `ReportPeriod`). Representan el día agregado. Así el evento de una publicación anónima no coincide con el `createdAt` público del reclamo.
- El evento guarda `user_id` y `building_id` (la tabla los exige) y **no** guarda `complaint_id`, títulos, descripciones, notas, motivos, tokens, IP, unidades ni rol.
- **Esto no es una garantía completa de anonimato.** Quien tenga acceso directo a la base puede inferir: si un solo residente actuó un día, el evento y el reclamo de ese día apuntan a él; los ids crecen en el mismo orden que los reclamos; y los agregados de comunidades pequeñas (un solo participante en una semana) revelan quién fue. GraphQL solo expone agregados, pero un agregado pequeño no impide toda inferencia.
- No se guarda el rol del usuario en el evento: los residentes únicos se cuentan por `user_id` sin cruzar con `users`, así que un cambio de rol posterior no reescribe la historia ni se inventa precisión.

### Contrato

```graphql
type Query { usageStats(from: ISO8601Date, to: ISO8601Date): UsageStats! }   # solo administradores

type UsageStats {
  period: ReportPeriod!
  publications: Int!
  newSupports: Int!
  participatingResidents: Int!
  weekly: [UsageWeekly!]!
  firstRecordedOn: ISO8601Date
}
type UsageWeekly { weekStart: ISO8601Date!  weekEnd: ISO8601Date!  publications: Int!  newSupports: Int!  participatingResidents: Int! }
```

Período, valores por defecto, límite de 366 días, `INVALID_PERIOD`, `UNAUTHENTICATED` y `FORBIDDEN` son los de `complaintStats` (sección de estadísticas). Los eventos se filtran siempre por la comunidad del administrador y por los dos tipos aprobados, y se agregan en PostgreSQL sin cargarlos en Ruby (3 consultas, que no crecen con los eventos ni con las semanas). El índice `index_usage_events_on_building_type_and_created_at` sirve a esas consultas.

| Campo | Fórmula y fuente | Unidad | Ejemplo |
|---|---|---|---|
| `publications` | `COUNT(*)` de `complaint_created` en el período | publicaciones | Ana publica el 3 y el 10 de nov → 2 |
| `newSupports` | `COUNT(*)` de `complaint_supported` en el período (sin el apoyo inicial) | apoyos | Ana apoya el 4, Bruno el 4 y el 11 → 3 |
| `participatingResidents` | `COUNT(DISTINCT user_id)` sobre ambos tipos | residentes únicos | Ana y Bruno → 2 |
| `weekly` | las mismas tres cifras por semana lunes–domingo de Santiago; semanas vacías con 0, en orden cronológico, primera y última recortadas al período | igual | 2–8 nov: 1, 2, 2; 9–15 nov: 1, 1, 2 |
| `firstRecordedOn` | día (Santiago) del primer evento `complaint_created` o `complaint_supported` de **la comunidad autenticada**, **sin importar el período**; `null` sin esos eventos | fecha | `2026-11-18` |

- **Los residentes semanales no suman el total**: son únicos por semana (Ana y Bruno aparecen en las dos semanas del ejemplo: 2 + 2 ≠ 2).
- **Participantes no son lectores.** Quien solo consulta no cuenta. No se llaman «usuarios activos».
- **`firstRecordedOn` no es la fecha de activación** ni prueba de que todo lo posterior esté completo: solo dice cuándo existe el primer registro. Que no haya eventos antes de esa fecha **no significa que no hubiera uso**. No hay porcentajes de adopción: su denominador (residentes de la comunidad) cambia con el tiempo y no tiene historia.

### Dos paneles distintos

| | `complaintStats` / `assemblyReport` | `usageStats` |
|---|---|---|
| Cuenta | reclamos **visibles hoy** creados en el período (también los anteriores a los eventos) | acciones exitosas **registradas** en el período, desde el primer evento |
| Ocultar | los quita de todas las cifras | **no borra ni repite** eventos |
| Restaurar | los devuelve | no cambia nada |

Por eso `publications` puede ser mayor que `totalComplaints` del mismo período (reclamos ocultos o anteriores a la medición), y no deben compararse como si fueran la misma cifra.

### Resolución de problemas

No hay un campo nuevo: se reutiliza `complaintStats.byStatus`. **Tasa de resolución de la cohorte** = reclamos `RESOLVED` / `totalComplaints` de los reclamos **creados en el período** y visibles, según su estado **actual**. **Si `totalComplaints` es 0 no hay tasa**: se muestra «sin datos», nunca 0 %. No es lo mismo que las **resoluciones ocurridas durante el período** (cambios a `RESOLVED` fechados en `status_changes`), que este incremento no calcula.

### Ejemplos con curl y Ruby

Requieren `curl` y Ruby, el servidor levantado (`bin/rails server`) y la base de desarrollo con los seeds y las migraciones al día (`bin/rails db:migrate`). Crean datos **temporales propios** (una comunidad con un administrador y dos residentes) y el último bloque borra solo eso, por id.

```bash
export PULSE_URL=http://localhost:3000/graphql
export PULSE_PASSWORD="$(ruby -rsecurerandom -e 'puts SecureRandom.hex(12)')"
pretty() { ruby -rjson -e 'puts JSON.pretty_generate(JSON.parse(STDIN.read))'; }
gql() {
  ruby -rjson -e 'puts JSON.generate(query: ARGV[0], variables: ARGV[1].to_s.empty? ? {} : JSON.parse(ARGV[1]))' "$1" "$2" \
    | curl -sS "$PULSE_URL" -H 'Content-Type: application/json' -H "Authorization: Bearer ${3:-$PULSE_TOKEN}" --data @-
}
sign_in() {
  gql 'mutation($email: String!, $password: String!) { signIn(email: $email, password: $password) { token } }' \
    "{\"email\":\"$1\",\"password\":\"$PULSE_PASSWORD\"}" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "signIn", "token")'
}
read -r BUILDING_ID ADMIN_ID ANA_ID BRUNO_ID < <(bin/rails runner '
  building = Building.create!(name: "Uso demo (temporal)")
  admin = User.create!(building: building, role: :admin, name: "Admin temporal", email: "admin.uso@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  ana = User.create!(building: building, name: "Ana temporal", email: "ana.uso@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  bruno = User.create!(building: building, name: "Bruno temporal", email: "bruno.uso@temporal.example", password: ENV.fetch("PULSE_PASSWORD"))
  puts [ building.id, admin.id, ana.id, bruno.id ].join(" ")
')
ADMIN_TOKEN=$(sign_in admin.uso@temporal.example)
ANA_TOKEN=$(sign_in ana.uso@temporal.example)
BRUNO_TOKEN=$(sign_in bruno.uso@temporal.example)
CATEGORY_ID=$(gql 'query { categories { id } }' '{}' "$ANA_TOKEN" | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "categories", 0, "id")')
CREATE='mutation($title: String!, $description: String!, $categoryId: ID!) {
  createComplaint(title: $title, description: $description, categoryId: $categoryId) { complaint { id supportsCount } }
}'
SUPPORT='mutation($complaintId: ID!) { supportComplaint(complaintId: $complaintId) { complaint { id supportsCount } } }'
USAGE='query($from: ISO8601Date, $to: ISO8601Date) {
  usageStats(from: $from, to: $to) {
    period { from to days }
    publications newSupports participatingResidents firstRecordedOn
    weekly { weekStart weekEnd publications newSupports participatingResidents }
  }
}'
```

**Acciones reales** que generan eventos: Ana publica, Bruno apoya (dos veces: el segundo apoyo no suma) y Ana apoya su propio reclamo (ya era su apoyo inicial, tampoco suma):

```bash
COMPLAINT_ID=$(gql "$CREATE" "{\"title\":\"Portón sin cerrar\",\"description\":\"El portón del subterráneo queda abierto\",\"categoryId\":\"$CATEGORY_ID\"}" "$ANA_TOKEN" \
  | ruby -rjson -e 'puts JSON.parse(STDIN.read).dig("data", "createComplaint", "complaint", "id")')
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$BRUNO_TOKEN" | pretty
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$BRUNO_TOKEN" | pretty
gql "$SUPPORT" "{\"complaintId\":\"$COMPLAINT_ID\"}" "$ANA_TOKEN" | pretty
```

**`usageStats` del administrador** (por defecto, los últimos 90 días): 1 publicación, 1 apoyo nuevo y 2 residentes participantes; la semana en curso trae las cifras y las anteriores van en cero:

```bash
gql "$USAGE" '{}' "$ADMIN_TOKEN" | pretty
```

**Un residente no puede consultarlo** (`FORBIDDEN`):

```bash
gql "$USAGE" '{}' "$ANA_TOKEN" | pretty
```

**Tasa de resolución** a partir de `complaintStats` (cohorte creada en el período, estado actual), con «sin datos» cuando no hay reclamos. El administrador resuelve el reclamo y se recalcula:

```bash
rate() {
  ruby -rjson -e '
    stats = JSON.parse(STDIN.read).dig("data", "complaintStats")
    total = stats.fetch("totalComplaints")
    resolved = stats.fetch("byStatus").find { |row| row["status"] == "RESOLVED" }.fetch("count")
    puts total.zero? ? "sin datos (0 reclamos)" : "resueltos #{resolved} de #{total} (#{(100.0 * resolved / total).round(1)} %)"
  '
}
STATS='query($from: ISO8601Date, $to: ISO8601Date) { complaintStats(from: $from, to: $to) { totalComplaints byStatus { status count } } }'
gql "$STATS" '{}' "$ADMIN_TOKEN" | rate
gql 'mutation($id: ID!) { updateComplaintStatus(complaintId: $id, status: RESOLVED) { complaint { id } } }' "{\"id\":\"$COMPLAINT_ID\"}" "$ADMIN_TOKEN" > /dev/null
gql "$STATS" '{}' "$ADMIN_TOKEN" | rate
gql "$STATS" '{"from":"2020-01-01","to":"2020-01-31"}' "$ADMIN_TOKEN" | rate
```

La última línea consulta un período sin reclamos: imprime «sin datos», no 0 %. Cambiar el estado no creó ningún evento (`usageStats` no cambia).

**Ruby** (sin `curl`): `usageStats` con `Net::HTTP`:

```bash
ADMIN_TOKEN="$ADMIN_TOKEN" ruby -rnet/http -rjson -ruri -e '
  uri = URI(ENV.fetch("PULSE_URL"))
  query = "query { usageStats { publications newSupports participatingResidents firstRecordedOn } }"
  request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{ENV.fetch("ADMIN_TOKEN")}")
  request.body = JSON.generate(query: query)
  response = Net::HTTP.start(uri.hostname, uri.port) { |http| http.request(request) }
  puts JSON.pretty_generate(JSON.parse(response.body).fetch("data"))
'
```

**Eventos creados** (solo tipo, día y cantidad; sin usuarios):

```bash
BUILDING_ID="$BUILDING_ID" bin/rails runner '
  UsageEvent.where(building_id: ENV.fetch("BUILDING_ID")).group(:event_type, :created_at).order(:event_type).count.each do |(type, day), count|
    puts "#{type} #{day.in_time_zone("America/Santiago").to_date} x#{count}"
  end
'
```

**Limpieza por id.** Cierra las sesiones y borra solo lo temporal (solo para la base de desarrollo):

```bash
for token in "$ADMIN_TOKEN" "$ANA_TOKEN" "$BRUNO_TOKEN"; do gql 'mutation { signOut { success } }' '{}' "$token" > /dev/null; done
BUILDING_ID="$BUILDING_ID" ADMIN_ID="$ADMIN_ID" ANA_ID="$ANA_ID" BRUNO_ID="$BRUNO_ID" bin/rails runner '
  building = Building.find(ENV.fetch("BUILDING_ID"))
  raise "no es la comunidad temporal" unless building.name == "Uso demo (temporal)"
  user_ids = %w[ADMIN_ID ANA_ID BRUNO_ID].map { |name| Integer(ENV.fetch(name)) }
  raise "usuarios de otra comunidad" unless User.where(id: user_ids).all? { |user| user.building_id == building.id }
  complaint_ids = Complaint.where(building_id: building.id).pluck(:id)
  puts "historial de estados borrado: #{StatusChange.where(complaint_id: complaint_ids).delete_all}"
  puts "apoyos borrados: #{ComplaintSupport.where(complaint_id: complaint_ids).delete_all}"
  puts "eventos borrados: #{UsageEvent.where(building_id: building.id).delete_all}"
  puts "reclamos borrados: #{Complaint.where(id: complaint_ids).delete_all}"
  puts "sesiones borradas: #{AuthToken.where(user_id: user_ids).delete_all}"
  puts "usuarios borrados: #{User.where(id: user_ids).delete_all}"
  building.delete
'
unset PULSE_PASSWORD BUILDING_ID ADMIN_ID ANA_ID BRUNO_ID ADMIN_TOKEN ANA_TOKEN BRUNO_TOKEN COMPLAINT_ID CATEGORY_ID CREATE SUPPORT USAGE STATS
```

**El paso del tiempo, en una base temporal dedicada.** No cambia el reloj del sistema ni fechas de datos existentes: crea y borra su propia base (`community_pulse_usage_demo`), usa `travel_to` solo dentro del proceso de `bin/rails runner`, muestra que dos acciones separadas por la medianoche de un domingo caen en días y semanas distintos, y comprueba el nombre de la base antes de borrarla:

```bash
export DATABASE_URL=postgresql:///community_pulse_usage_demo RAILS_ENV=test
bin/rails db:create db:schema:load
bin/rails runner '
  require "active_support/testing/time_helpers"
  include ActiveSupport::Testing::TimeHelpers
  puts "base: #{ActiveRecord::Base.connection_db_config.database}"
  zone = ReportPeriod.zone
  category = Category.create!(name: "Demo", slug: "demo")
  building = Building.create!(name: "Uso tiempo demo")
  ana = User.create!(building: building, name: "Ana", email: "ana@temporal.example", password: SecureRandom.hex(12))
  bruno = User.create!(building: building, name: "Bruno", email: "bruno@temporal.example", password: SecureRandom.hex(12))
  travel_to(zone.local(2026, 11, 22, 23, 59, 30)) do
    complaint = Complaint.open_for!(author: ana, category: category, title: "Aviso", description: "Detalle")
    Complaint.support!(complaint_id: complaint.id, by: bruno)
  end
  travel_to(zone.local(2026, 11, 23, 0, 0, 30)) { Complaint.open_for!(author: ana, category: category, title: "Otro aviso", description: "Más detalle") }
  UsageEvent.order(:id).each { |event| puts "#{event.event_type} día=#{event.created_at.in_time_zone("America/Santiago").to_date}" }
  report = UsageReport.new(building_id: building.id, period: ReportPeriod.new(from: Date.new(2026, 11, 16), to: Date.new(2026, 11, 29)))
  puts "publicaciones=#{report.publications} apoyos=#{report.new_supports} residentes=#{report.participating_residents} primero=#{report.first_recorded_on}"
  report.weekly.each { |week| puts "#{week.week_start}..#{week.week_end} pub=#{week.publications} apoyos=#{week.new_supports} residentes=#{week.participating_residents}" }
'
bin/rails runner 'puts "se borrará: #{ActiveRecord::Base.connection_db_config.database}"'
bin/rails db:drop
unset DATABASE_URL RAILS_ENV
```

## Decisiones de modelo

- **Comunidad del usuario inmutable.** `User.building_id` es de solo lectura (`attr_readonly`) después de crear el registro. Los reclamos, apoyos, incidentes, sanciones y eventos validan que sus usuarios pertenezcan a la misma comunidad; si un usuario cambiara de comunidad, esos registros quedarían incoherentes. En la versión de Rails instalada, intentar asignar `building_id` o `building` a un usuario persistido lanza `ActiveRecord::ReadonlyAttributeError`, y `update_column`/`update_columns` lanzan `ActiveRecord::ActiveRecordError`. En todos los casos la comunidad guardada no cambia.
- **Coherencia entre comunidades.** Se valida en los modelos (concern `CommunityMembers`) y con claves foráneas simples. Las claves foráneas compuestas quedan para una evaluación posterior.
- **Borrado.** El historial no se borra: las relaciones de `Building`, `Category`, `User` y `Complaint` con registros dependientes usan `restrict_with_error`. Los `auth_tokens` de un usuario se eliminan con él solo si el borrado procede.
