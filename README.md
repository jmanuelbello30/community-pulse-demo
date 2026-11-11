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

## Decisiones de modelo

- **Comunidad del usuario inmutable.** `User.building_id` es de solo lectura (`attr_readonly`) después de crear el registro. Los reclamos, apoyos, incidentes, sanciones y eventos validan que sus usuarios pertenezcan a la misma comunidad; si un usuario cambiara de comunidad, esos registros quedarían incoherentes. En la versión de Rails instalada, intentar asignar `building_id` o `building` a un usuario persistido lanza `ActiveRecord::ReadonlyAttributeError`, y `update_column`/`update_columns` lanzan `ActiveRecord::ActiveRecordError`. En todos los casos la comunidad guardada no cambia.
- **Coherencia entre comunidades.** Se valida en los modelos (concern `CommunityMembers`) y con claves foráneas simples. Las claves foráneas compuestas quedan para una evaluación posterior.
- **Borrado.** El historial no se borra: las relaciones de `Building`, `Category`, `User` y `Complaint` con registros dependientes usan `restrict_with_error`. Los `auth_tokens` de un usuario se eliminan con él solo si el borrado procede.
