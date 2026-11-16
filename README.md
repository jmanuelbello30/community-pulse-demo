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

## Decisiones de modelo

- **Comunidad del usuario inmutable.** `User.building_id` es de solo lectura (`attr_readonly`) después de crear el registro. Los reclamos, apoyos, incidentes, sanciones y eventos validan que sus usuarios pertenezcan a la misma comunidad; si un usuario cambiara de comunidad, esos registros quedarían incoherentes. En la versión de Rails instalada, intentar asignar `building_id` o `building` a un usuario persistido lanza `ActiveRecord::ReadonlyAttributeError`, y `update_column`/`update_columns` lanzan `ActiveRecord::ActiveRecordError`. En todos los casos la comunidad guardada no cambia.
- **Coherencia entre comunidades.** Se valida en los modelos (concern `CommunityMembers`) y con claves foráneas simples. Las claves foráneas compuestas quedan para una evaluación posterior.
- **Borrado.** El historial no se borra: las relaciones de `Building`, `Category`, `User` y `Complaint` con registros dependientes usan `restrict_with_error`. Los `auth_tokens` de un usuario se eliminan con él solo si el borrado procede.
