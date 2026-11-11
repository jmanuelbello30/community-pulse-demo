# Global category catalog. Required in every environment.
# Idempotent: a category is looked up by slug and only created when missing,
# so the name and keywords of an existing category are never overwritten.
class CategoryCatalog
  ENTRIES = [
    { name: "Agua", slug: "agua", keywords: %w[agua fuga gotera cañería presión medidor] },
    { name: "Luz", slug: "luz", keywords: %w[luz electricidad apagón luminaria cortocircuito tablero] },
    { name: "Ascensores", slug: "ascensores", keywords: %w[ascensor elevador botonera atascado cabina] },
    { name: "Ruido", slug: "ruido", keywords: %w[ruido música fiesta ladridos obras vibración] },
    { name: "Seguridad", slug: "seguridad", keywords: %w[seguridad portón cámara cerradura robo acceso] },
    { name: "Áreas comunes", slug: "areas-comunes", keywords: [ "piscina", "gimnasio", "jardín", "salón comunal", "cancha", "juegos" ] },
    { name: "Limpieza", slug: "limpieza", keywords: %w[limpieza basura desechos escaleras fumigación] },
    { name: "Otros", slug: "otros", keywords: %w[otros sugerencia consulta propuesta] }
  ].freeze

  def self.call
    ENTRIES.each do |entry|
      Category.find_or_create_by!(slug: entry[:slug]) do |category|
        category.name = entry[:name]
        category.keywords = entry[:keywords]
      end
    end
  end
end
