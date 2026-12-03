Rails.application.routes.draw do
  post "/graphql", to: "graphql#execute"
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Mirror the Angular routes without swallowing unknown assets or API paths.
  scope format: false do
    root "spa#show"
    get "/index.html", to: "spa#show"
    %w[ingresar sin-acceso sin-conexion residente residente/reclamos residente/reclamos/nuevo resumen asamblea reclamos].each do |path|
      get path, to: "spa#show"
    end
    %w[residente/reclamos/:id resumen/reclamos/:id reclamos/:id].each do |path|
      get path, to: "spa#show", id: /[1-9]\d*/
    end
  end
end
