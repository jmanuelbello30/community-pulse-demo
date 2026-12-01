# Explicit demo complaints, in order, per community. Fictional data.
#
# - age:       days between the complaint and the first seed run
# - supports:  number of supporters, author excluded (residents only)
# - anonymous: marks the complaint as anonymous
# - hidden:    reason for hiding the complaint (nil when visible)
#
# The author of each complaint is the resident at (row index % number of
# residents) of its community, so the data is deterministic.
class DemoData
  COMPLAINTS = {
    torres: [
      { category: "agua", title: "Fuga de agua en el estacionamiento B", description: "Hay un charco permanente junto a la columna 7 y el piso está resbaloso.", status: :new, age: 2, supports: 3 },
      { category: "agua", title: "Baja presión de agua en el piso 3", description: "Desde hace dos semanas el agua sale con muy poca fuerza por las mañanas.", status: :in_review, age: 12, supports: 2 },
      { category: "agua", title: "Gotera en el pasillo del segundo piso", description: "Cae agua del techo cuando llueve, cerca del departamento 204.", status: :resolved, age: 45, supports: 4 },
      { category: "agua", title: "Agua turbia por la mañana", description: "Durante la primera hora del día el agua sale con color amarillento.", status: :new, age: 5, supports: 1, anonymous: true },
      { category: "agua", title: "Medidor comunitario con lectura errónea", description: "La lectura del medidor general no coincide con la suma de los consumos.", status: :in_progress, age: 30, supports: 2 },
      { category: "luz", title: "Luminaria quemada en la escalera norte", description: "Los tramos entre el piso 4 y el 6 quedan completamente a oscuras.", status: :resolved, age: 38, supports: 3 },
      { category: "luz", title: "Cortes de luz frecuentes en áreas comunes", description: "Se apagan los pasillos varias veces por semana durante la noche.", status: :in_progress, age: 21, supports: 4 },
      { category: "luz", title: "Sensor de movimiento del lobby no funciona", description: "La luz del lobby no se enciende al entrar y hay que usar el interruptor.", status: :new, age: 1, supports: 0 },
      { category: "ascensores", title: "Ascensor 1 se detiene entre pisos", description: "Dos veces este mes se quedó detenido unos minutos con personas dentro.", status: :in_review, age: 9, supports: 4 },
      { category: "ascensores", title: "Ruido metálico en el ascensor 2", description: "Se escucha un golpeteo al subir, sobre todo pasando el piso 5.", status: :new, age: 4, supports: 1 },
      { category: "ascensores", title: "Botonera del ascensor sin luz", description: "Los botones no se iluminan y es difícil ver el piso seleccionado.", status: :resolved, age: 60, supports: 2 },
      { category: "ruido", title: "Fiestas ruidosas pasada la medianoche", description: "Todos los fines de semana hay música alta hasta la madrugada.", status: :new, age: 3, supports: 3, anonymous: true, hidden: "Lenguaje inapropiado en la descripción" },
      { category: "ruido", title: "Obras en horario no permitido", description: "Se realizan trabajos con taladro antes de las 8 de la mañana.", status: :in_review, age: 15, supports: 2 },
      { category: "ruido", title: "Ladridos constantes en el piso 4", description: "Un perro ladra durante horas cuando su dueño sale de casa.", status: :in_progress, age: 25, supports: 1, anonymous: true },
      { category: "ruido", title: "Música alta en la terraza", description: "La terraza se usa para reuniones con altavoces hasta tarde.", status: :resolved, age: 70, supports: 1 },
      { category: "seguridad", title: "Puerta de acceso peatonal no cierra", description: "El cierre automático falla y la puerta queda entreabierta.", status: :new, age: 6, supports: 3, anonymous: true },
      { category: "seguridad", title: "Cámara del estacionamiento sin funcionar", description: "La cámara del nivel -1 no muestra imagen desde la semana pasada.", status: :in_review, age: 18, supports: 2 },
      { category: "areas-comunes", title: "Juegos infantiles en mal estado", description: "El columpio tiene una cadena floja y el tobogán está astillado.", status: :new, age: 7, supports: 2, hidden: "Reclamo duplicado" },
      { category: "areas-comunes", title: "Piscina sin mantenimiento", description: "El agua está verdosa y el filtro hace ruido al encenderse.", status: :in_progress, age: 33, supports: 4 },
      { category: "limpieza", title: "Basura acumulada en el cuarto de desechos", description: "El cuarto huele mal y los contenedores no se vacían a tiempo.", status: :new, age: 8, supports: 2 },
      { category: "limpieza", title: "Limpieza insuficiente de escaleras", description: "Se acumula polvo en los escalones y barandas de todos los pisos.", status: :in_review, age: 11, supports: 1 },
      { category: "otros", title: "Solicitud de punto de reciclaje", description: "Proponemos instalar contenedores para separar vidrio, papel y plástico.", status: :in_review, age: 14, supports: 2 }
    ],
    vista: [
      { category: "agua", title: "Tubería rota en el jardín central", description: "Brota agua del suelo cerca del sendero y el césped está inundado.", status: :in_progress, age: 14, supports: 3 },
      { category: "agua", title: "Falta de agua caliente en el gimnasio", description: "Las duchas del gimnasio solo tienen agua fría desde el lunes.", status: :new, age: 2, supports: 1 },
      { category: "agua", title: "Tanque de agua con mal olor", description: "El agua del bloque B huele a humedad durante las mañanas.", status: :resolved, age: 50, supports: 2 },
      { category: "luz", title: "Postes del camino peatonal sin luz", description: "Tres postes del camino hacia el portón principal no encienden.", status: :in_progress, age: 20, supports: 3 },
      { category: "luz", title: "Tablero eléctrico expuesto en el sótano", description: "La puerta del tablero no cierra y hay cables a la vista.", status: :in_review, age: 10, supports: 2, anonymous: true },
      { category: "luz", title: "Luz intermitente en el pasillo del bloque C", description: "La luz del tercer piso parpadea de forma constante.", status: :new, age: 4, supports: 1 },
      { category: "ascensores", title: "Ascensor fuera de servicio por una semana", description: "El único ascensor del bloque A está detenido y hay adultos mayores.", status: :in_progress, age: 16, supports: 3 },
      { category: "ascensores", title: "Puertas del ascensor cierran con brusquedad", description: "Las puertas se cierran de golpe y casi atrapan a los niños.", status: :in_review, age: 3, supports: 0 },
      { category: "ruido", title: "Ruido de maquinaria de la bomba de agua", description: "La bomba produce un zumbido fuerte que se escucha en el piso 1.", status: :in_review, age: 13, supports: 2 },
      { category: "ruido", title: "Reunión ruidosa en el salón comunal", description: "Una celebración en el salón terminó pasada la una de la madrugada.", status: :resolved, age: 55, supports: 1, anonymous: true },
      { category: "seguridad", title: "Portón vehicular se queda abierto", description: "El portón tarda varios minutos en cerrar y entran personas ajenas.", status: :new, age: 5, supports: 2 },
      { category: "seguridad", title: "Falta de iluminación en la entrada nocturna", description: "La caseta de ingreso queda casi sin luz después de las 9 de la noche.", status: :resolved, age: 65, supports: 3 },
      { category: "areas-comunes", title: "Banca rota en el área de descanso", description: "Una de las bancas perdió el respaldo y puede lastimar a alguien.", status: :new, age: 6, supports: 1 },
      { category: "areas-comunes", title: "Cancha deportiva con grietas", description: "Hay grietas profundas en el piso de la cancha cerca del aro norte.", status: :in_review, age: 17, supports: 3 },
      { category: "areas-comunes", title: "Gimnasio sin ventilación suficiente", description: "El ventilador no funciona y el ambiente se vuelve irrespirable.", status: :in_progress, age: 28, supports: 2, anonymous: true },
      { category: "limpieza", title: "Contenedores de basura desbordados", description: "Los contenedores del bloque D están llenos y se riega la basura.", status: :new, age: 1, supports: 2, hidden: "Publicado por error" },
      { category: "limpieza", title: "Limpieza de vidrios pendiente", description: "Los vidrios del lobby llevan meses sin limpiarse por fuera.", status: :resolved, age: 75, supports: 1 },
      { category: "otros", title: "Propuesta de huerto comunitario", description: "Sugerimos habilitar un espacio verde para un huerto compartido.", status: :new, age: 9, supports: 3 }
    ]
  }.freeze
end
