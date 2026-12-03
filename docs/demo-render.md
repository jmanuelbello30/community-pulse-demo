# Demo de Community Pulse en Render y Neon

**Fuente:** repositorio público [community-pulse-demo](https://github.com/jmanuelbello30/community-pulse-demo), rama `main`. El [Blueprint](../render.yaml) describe un Web Service Docker **Free**; no crea bases ni publica cambios de forma automática. PostgreSQL se aprovisiona en **Neon Free**, no en Render. Usa destinos separados para el ensayo y para David, dentro de las cuotas vigentes.

## Preparar Neon antes del primer despliegue

1. Crea cuatro bases vacías por destino en Neon. Para David: `community_pulse_demo_david`, `community_pulse_demo_david_cache`, `community_pulse_demo_david_queue` y `community_pulse_demo_david_cable`. Para ensayo, utiliza el mismo esquema de nombres con `ensayo` en vez de `david`. No importes respaldos de otras bases ni datos reales. Puedes usar varias bases en una misma rama; no hacen falta cuatro proyectos.
2. En **Connect**, obtiene las cuatro URLs **directas** (sin `-pooler`), conservando TLS y los demás parámetros de Neon. Inyéctalas en una terminal privada junto con la clave Rails y las variables del cargador, mediante un gestor de secretos. No las pases como argumentos, ni actives `set -x`. Los [nombres y ejemplos](../.env.example) son ficticios: no uses ese archivo como fuente de secretos reales.
3. Desde la raíz del mismo commit que se desplegará, verifica que las cuatro configuraciones apuntan a las bases vacías del destino, no a una base habitual. Después ejecuta explícitamente:

   ```bash
   bundle install
   RAILS_ENV=production bin/rails db:prepare
   RAILS_ENV=production bin/rails demo:prepare
   ```

   Render Free no ofrece shell, tareas puntuales ni predeploy. La preparación anterior se ejecuta desde una máquina autorizada, no desde un endpoint público, el build de Docker ni el arranque del servicio. En esta configuración `SKIP_DB_PREPARE=1` desactiva la preparación automática del entrypoint. Repite `db:prepare` al publicar cambios de esquema. El cargador comprueba el nombre de la base y no reinicia los datos; si avisa que el caso fue usado o que cambió el mes, prepara otro destino dedicado en vez de alterar el anterior.

| Variables | Dónde se cargan |
|---|---|
| `DATABASE_URL`, `CACHE_DATABASE_URL`, `QUEUE_DATABASE_URL`, `CABLE_DATABASE_URL` | En **Environment** del servicio de Render y en la terminal privada de preparación. Son las URLs de `primary`, `cache`, `queue` y `cable`, respectivamente. |
| `RAILS_MASTER_KEY` | En **Environment** de Render y en la terminal privada. Debe corresponder a `config/credentials.yml.enc`. Nunca como argumento de build ni archivo del repositorio. |
| `DEMO_DATABASE_NAME`, `DEMO_RESIDENT_PASSWORD`, `DEMO_ADMIN_PASSWORD` | Solo en la terminal de preparación. Nombre exacto de la base principal y dos contraseñas largas, distintas y generadas fuera del repositorio. Mantén las credenciales en un gestor privado; no van en Render ni en Angular. |
| `PORT`, `THRUSTER_HTTP_PORT`, `THRUSTER_TARGET_PORT`, `WEB_CONCURRENCY`, `RAILS_MAX_THREADS`, `SKIP_DB_PREPARE` | Configuración no secreta del Blueprint. `PORT` y `THRUSTER_HTTP_PORT` coinciden; Thruster usa `THRUSTER_TARGET_PORT` para Puma. Deja `SOLID_QUEUE_IN_PUMA` sin definir para esta demo. |

## Publicar en Render

El operador publica primero el commit revisado en el repositorio público. En Render importa el Blueprint o crea un Web Service **Free / Docker** con ese repositorio, `main`, raíz del repositorio, Dockerfile `./Dockerfile`, **Docker Command** vacío y comprobación `/up`. Si creas dos servicios, asigna un nombre distinto al de ensayo. Añade las variables en el panel y ejecuta el despliegue manual una vez preparada la base.

Docker ejecuta `npm ci` y `npm run build -- --configuration=production` en la etapa Node 24. La salida de Angular está en `frontend/dist/community-pulse/browser/` en un build local: el contenedor sirve los archivos estáticos y entrega el HTML de las rutas Angular sin caché. El comando del contenedor es `./bin/thrust ./bin/rails server`. Render termina HTTPS; `POST /graphql` comparte el mismo origen, sin CORS ni proxy de desarrollo. Un asset inexistente debe devolver 404, no el HTML de Angular.

## Verificación antes de compartir

1. En ensayo, abre ambos enlaces directos por HTTPS y recárgalos. Inicia sesión como Ana (`ana.morales@demo.example`) y Marcos (`marcos.vidal@demo.example`) en perfiles distintos. La pantalla de ingreso no conserva el enlace de destino: vuelve a abrirlo después de autenticarte.
2. Abre `/asamblea` **sin parámetros de período**. En «Reclamos con más apoyos» localiza «Ruido persistente y descalce en ascensor torre B» con **3 apoyos**. Como Ana, abre `/residente/reclamos/<id>`, apóyalo y comprueba **4 apoyos**. Al volver a abrir el detalle no debe ofrecer un segundo apoyo. Recarga Asamblea y comprueba que la misma fila muestra **4**, sin exigir una posición concreta.
3. En el servicio de David, usa las mismas rutas con el ID de **su** base. Verifica ambos accesos y las lecturas, pero no pulses **Apoyar**: el ascensor debe mostrar **3**, con el botón disponible en la sesión de Ana. Comparte los dos enlaces y las credenciales por canales separados. Para localizar el ID sin mostrar credenciales, usa `RAILS_ENV=production bin/rails runner 'require Rails.root.join("db/seeds/hosted_demo"); puts Complaint.visible_in(Building.find_by!(name: HostedDemo::BUILDING_NAME).id).find_by!(title: HostedDemo::ELEVATOR_TITLE).id'` en el entorno privado del destino.
4. Comprueba la primera visita después de al menos 15 minutos sin tráfico en Render Free. Mide desde que abres la página hasta que termina de cargar el reporte; Neon Free también puede estar suspendido. No uses un servicio de *keep-alive*. `/up` solo confirma el arranque; la lectura autenticada de Asamblea confirma el acceso a datos.
5. Antes de compartir, verifica que los secretos no estén en Git, el contexto o las capas de Docker, el JavaScript servido ni los logs del build, arranque o login. No incluyas capturas que muestren formularios de secretos. No reutilices las contraseñas públicas de desarrollo.
