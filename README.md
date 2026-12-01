# Community Pulse

## 1. Qué hace Community Pulse

Community Pulse es un **MVP de gestión de reclamos y sugerencias para condominios**. Por ejemplo, una vecina reporta que no se enciende la luz del vestíbulo. Otros residentes que tienen el mismo problema apoyan ese reclamo en vez de publicar otro. La administración revisa el caso y, cuando se arregla el sensor, lo cierra explicando qué se hizo. En la asamblea, el reporte del período permite comparar ese reclamo con otros y usar los apoyos como una señal para decidir qué atender primero.

| Rol | Qué puede hacer |
| --- | --- |
| Residente | Buscar reclamos de su comunidad, publicar con nombre o en anónimo, revisar coincidencias, apoyar o denunciar reclamos ajenos y consultar las resoluciones. |
| Administrador | Consultar el Resumen, gestionar estados e historial, revisar denuncias, ocultar o restaurar publicaciones y preparar un reporte imprimible para la Asamblea. |

## 2. Cómo levantarlo localmente

### Requisitos

La guía se verificó en Linux. Si usas Windows, ejecuta los comandos en la terminal de Ubuntu en WSL, con Ruby y Node instalados allí, no en Windows.

- **Ruby 3.4.11** ([`.ruby-version`](.ruby-version)) y **Bundler 4.0.22** ([`Gemfile.lock`](Gemfile.lock)). Si falta esa versión de Bundler, instálala con `gem install bundler -v 4.0.22` después de activar Ruby.
- **Node.js 24** y **npm 11.19.1**. Si usas `mise`, ejecuta `mise install` desde `frontend/` para preparar Node. El proyecto no requiere una instalación global de Angular CLI.
- **PostgreSQL local en ejecución**, con `psql` y un rol con permiso `CREATEDB`; no necesita ser superusuario. La guía se probó con PostgreSQL 18.6. En Ubuntu, instala `libpq-dev` si la gema `pg` necesita compilarse.
- **Git** para descargar el repositorio.

Ejecuta un paso a la vez. Deja abiertas las dos terminales de los servidores mientras pruebas la aplicación.

1. **Clona el repositorio una sola vez.**

   ```bash
   git clone https://github.com/jmanuelbello30/community-pulse.git
   cd community-pulse
   ```

   Rails está en esta carpeta y Angular en `frontend/`. No hay un segundo repositorio que clonar.

2. **Instala las dependencias de Rails y Angular.** Desde la raíz:

   ```bash
   bundle install
   ```

   Entra a `frontend/` con `cd frontend`. Allí, comprueba que `node --version` muestre la versión 24 y ejecuta:

   ```bash
   npm ci
   ```

   Si usas `mise` sin activarlo en el shell, antepón `mise exec --` a los comandos de Ruby o Node, en la carpeta indicada. Cuando termine la instalación de Angular, vuelve a la raíz con `cd ..`.

3. **Comprueba la conexión local a PostgreSQL.**

   ```bash
   pg_isready
   psql -d postgres -c 'SELECT current_user;'
   ```

   PostgreSQL debe aceptar conexiones y `psql` debe mostrar tu rol. Con la [configuración predeterminada](config/database.yml), Rails se conecta por socket local con el usuario del sistema y usa `community_pulse_development`. Si en Ubuntu aún no existe ese rol, un administrador local puede crearlo una sola vez con `sudo -u postgres createuser --createdb "$USER"`. Si usas otra configuración, define `DATABASE_URL` con los datos de **tu base local** antes de preparar la base y conserva esa variable en la terminal de Rails. No hace falta crear un `.env` para la configuración predeterminada.

4. **Crea la base, aplica las migraciones y carga los datos ficticios.** Desde la raíz:

   ```bash
   bin/rails db:create
   bin/rails db:migrate
   bin/rails db:seed
   ```

   Al terminar, una base nueva tiene dos comunidades, once cuentas y cuarenta reclamos de ejemplo. Los datos de demostración no se cargan en producción.

5. **Arranca los dos servidores.** En la primera terminal, desde la raíz:

   ```bash
   bin/rails server -p 3000
   ```

   Rails escucha en `http://localhost:3000`. En otra terminal, entra a la carpeta del repositorio y ejecuta:

   ```bash
   cd frontend
   npm start
   ```

   Angular anuncia `http://localhost:4200` y reenvía las solicitudes de `/graphql` a Rails. Abre **[http://localhost:4200](http://localhost:4200)**: debes ver el formulario de ingreso, no la API de Rails.

6. **Entra con una cuenta local.** Usa el correo y la contraseña en el formulario **Ingresar**. No hace falta registrarse ni copiar un token.

   | Rol | Correo ficticio | Pantalla al entrar |
   | --- | --- | --- |
   | Residente | `ana.morales@demo.example` | Listado de la comunidad |
   | Administrador | `marcos.vidal@demo.example` | Resumen |

   Ambas cuentas pertenecen a **Torres del Sol** y usan la contraseña ficticia `demo-pulse-2026`, solo para estos datos locales. Para probar ambos roles a la vez, abre [http://localhost:4200](http://localhost:4200) en una ventana normal e ingresa como Ana. Abre la misma URL en una ventana de incógnito e ingresa como Marcos. También puedes usar dos perfiles distintos del navegador, uno por cuenta. Ambas sesiones usan los mismos datos locales, así que puedes alternar entre ellas sin cerrar sesión.

## 3. Cómo probarlo

**Orden del recorrido:** Ana apoya el reclamo del sensor (paso 1 de residente), Marcos lo resuelve (pasos 1 y 2 de administrador) y Ana vuelve a abrirlo para leer la explicación pública (paso 3 de residente).

### Como residente

1. Entra como Ana. Busca **Sensor de movimiento del lobby no funciona**, pulsa **Buscar** y abre **Ver detalle**. Es un reclamo ajeno que, con datos recién cargados, tiene cero apoyos. Pulsa **Apoyar**: debe aparecer «Apoyo registrado» y el contador debe subir a uno.
2. Busca **Gotera en el pasillo del segundo piso**. Ya está resuelto en los datos de ejemplo, pero no tiene una explicación pública. En **Resolución** verás «No se registró una explicación para esta resolución».
3. Después de que Marcos cierre el reclamo del sensor en el recorrido siguiente, vuelve a abrirlo. Debes ver **Resuelto** y la explicación completa en **Resolución**, sin acciones para apoyar ni denunciar.

### Como administrador

1. Entra como Marcos y revisa **Resumen**. Verás cifras y un ranking de los reclamos visibles de Torres del Sol. Si el período actual está vacío, cambia a un mes cercano a la primera carga de los datos: los reclamos de ejemplo tienen fechas relativas a esa carga.
2. En **Gestión**, selecciona **Luz** y **Nuevo**, y abre **Sensor de movimiento del lobby no funciona**. Elige **Resuelto** en **Nuevo estado**, escribe `Se reemplazó el sensor y se comprobó que la luz se enciende al entrar.` en **Nota de cierre (obligatoria)** y pulsa **Guardar cambio de estado**. El detalle debe quedar en **Resuelto** y el historial debe sumar una entrada. Ya puedes completar el paso 3 del recorrido de Ana.
3. En **Asamblea**, elige un período con datos. Verás el período seleccionado, las cifras y el ranking. **Imprimir reporte** abre la vista de impresión del navegador.

**Para probar una denuncia pendiente:** los seeds no incluyen denuncias pendientes ni resoluciones públicas; el cierre del sensor se prepara en el recorrido anterior. Para crear una denuncia, entra como Ana, busca **Ruido metálico en el ascensor 2** y, en su detalle, elige **Denunciar reclamo → Uso indebido → Enviar denuncia**. Después, como Marcos, abre **Gestión** y cambia el filtro **Denuncias** a **Con denuncias pendientes**. El reclamo debe aparecer ahí. Un reclamo oculto de ejemplo no equivale a una denuncia pendiente.

## 4. Decisiones técnicas

- **GraphQL en Rails, interfaz en Angular.** Angular solicita los campos que necesita cada pantalla; Rails concentra las validaciones y los permisos y guarda los datos en PostgreSQL. Ambos forman parte de la aplicación local.
- **Aislamiento por comunidad.** Rails toma la comunidad de la cuenta autenticada, no de un filtro enviado por el navegador. Ser administrador no habilita el acceso a otros condominios.
- **Anonimato.** La aplicación conserva la autoría en la base para aplicar las reglas del reclamo, pero no devuelve el nombre ni la unidad de un autor anónimo, tampoco a administración. El texto que se escribe en el reclamo puede revelar información por sí mismo: evita incluir datos personales.
- **Un apoyo por residente, sin autoapoyo.** Un apoyo indica que otra cuenta de la comunidad comparte el problema. Repetirlo no suma otro, y el autor no puede apoyarse a sí mismo.
- **Resolver no es ocultar.** Resolver cierra el problema definitivamente y exige una explicación pública de hasta 500 caracteres. Conserva el historial y los apoyos, pero no acepta nuevos apoyos ni denuncias. Ocultar es una decisión de moderación: retira la publicación de las vistas públicas y los reportes sin cerrar el problema. Se puede restaurar la visibilidad sin modificar el estado ni la resolución. Las denuncias pendientes pueden revisarse después del cierre.

## 5. Alcance y limitaciones

El MVP incluye el flujo residente de publicación, búsqueda, apoyo y denuncia y el flujo administrativo de seguimiento, moderación y reporte por período. Los reclamos similares ayudan a encontrar publicaciones relacionadas, pero no impiden publicar un problema distinto.

No existe una sección **Mis reclamos**: el listado general identifica los propios con **Tu reclamo**. El autor no puede editar ni eliminar una publicación, y el sistema no le envía una notificación cuando administración la oculta. La confirmación que aparece tras publicar no es un sistema de notificaciones. El reporte ayuda a preparar la asamblea; no decide prioridades ni gestiona reparaciones.

## 6. Pruebas

**Rails (Minitest), desde la raíz:**

```bash
bin/rails test
```

Usa la base de test, separada de desarrollo. Si configuraste un `DATABASE_URL` para arrancar Rails, ejecuta las pruebas en otra terminal sin esa variable o configura una URL específica para test. El rol local necesita `CREATEDB` para las bases de los procesos paralelos.

**Angular (Vitest), desde `frontend/`:**

```bash
npm run test:ci
```

El comando ejecuta la suite una vez, sin quedar a la espera de cambios.

### Para profundizar

- [Guía técnica del frontend](frontend/README.md): comandos, sesión, pantallas, reporte y casos de aceptación.
- [Tipos y operaciones GraphQL](app/graphql/): código fuente de los contratos y sus reglas. El esquema actual se puede consultar desde la raíz con `bin/rails runner 'puts CommunityPulseSchema.to_definition'`.

### Trabajar con OpenCode

Las convenciones, el alcance y el flujo de trabajo están en [`AGENTS.md`](AGENTS.md).
