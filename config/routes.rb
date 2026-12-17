require 'sidekiq/web'
require 'sidekiq-scheduler/web'
require 'sidekiq_unique_jobs/web'

Rails.application.routes.draw do
  # For details on the DSL available within this file, see http://guides.rubyonrails.org/routing.html

  root 'client_app#index'

  ActiveAdmin.routes(self)

  constraints AdminConstraint.new do
    mount Sidekiq::Web => '/sidekiq'
  end

  mount Rswag::Api::Engine => '/api-docs'
  mount Rswag::Ui::Engine => '/api-docs' # unless Rails.env.production? # TODO: add A9n constraint

  devise_for :users,
             controllers: {
               sessions: 'sessions',
               passwords: 'passwords'
             }

  # Devise has no standalone screen for either end of a password reset: `create`
  # redirects to the sign-in form with a flash, `update` signs the user in and
  # drops them on the map. Neither is where someone mid-reset wants to be, and
  # nearly all of these flows start in a mail app on a phone. These two GETs give
  # those moments a page. Inside `devise_scope` so `devise_mapping` is set and
  # the Devise view helpers work — see app/controllers/passwords_controller.rb.
  devise_scope :user do
    get 'users/password/sent', to: 'passwords#sent', as: :password_sent
    get 'users/password/updated', to: 'passwords#updated', as: :password_updated
  end

  get 'map', to: redirect('/', status: 302)
  get 'mobile_map', to: redirect('/new_map', status: 302)
  get 'fixed_map', to: redirect('/new_map', status: 302)

  # AB session share url
  get 's/:url_token' => 'measurement_sessions#show',
      :constraints => {
        query_string: /.+/
      },
      :as => :short_session

  # GOV session share url
  get 'g/:url_token' => 'station_links#show',
      :constraints => {
        query_string: /.+/
      },
      :as => :short_station

  get 'l/:slug' => 'shortened_urls#show', as: :short_link

  namespace :api do
    namespace :v2 do
      namespace :data do
        resources :sessions, only: [] do
          collection { get :last }
        end
      end
    end

    resources :measurement_sessions, path: 'sessions', only: %i[create] do
      collection do
        get :export
        get :export_by_uuid
      end
    end

    post 'realtime/measurements' => 'v3/fixed_streaming/measurements#create'
    get 'realtime/sync_measurements' => 'v3/fixed_polling/sessions#show'

    get 'averages' => 'averages#index'
    get 'averages2' => 'averages#index2'
    resources :thresholds, only: %i[show], id: /.*/
    resource :region, only: %i[show], controller: 'mobile_regions'
    resource :fixed_region, only: %i[show]
    resource :user, only: %i[show create update destroy] do
      resources :sessions, only: %i[show], controller: 'user_sessions' do
        collection do
          post :sync_with_versioning
          post :update_session
          post :delete_session
          post :delete_session_streams
        end
      end
      get 'sessions/:uuid' => 'user_sessions#show'
      post 'settings', to: 'users#settings'
      post 'delete_account_send_code',
           to: 'confirmation_code#request_account_deletion'
      post 'delete_account_confirm',
           to: 'users#delete_account_with_confirmation_code'
    end
    resources :sensors, only: %i[index]

    namespace :realtime do
      resources :sessions, only: %i[create show]
    end

    namespace :fixed do
      get 'sessions/:id/streams' => 'sessions#show_all_streams'
      get 'streams/:id' => 'streams#show'
      get 'autocomplete/tags' => 'autocomplete#tags'

      namespace :dormant do
        get 'sessions' => 'sessions#index'
      end

      namespace :active do
        get 'sessions' => 'sessions#index'
        get 'sessions2' => 'sessions#index2'
      end

      resources :threshold_alerts, only: %i[index create destroy]
      post 'destroy_alert' => 'threshold_alerts#destroy_alert'
    end

    namespace :mobile do
      get 'sessions' => 'sessions#index'
      get 'sessions2/:id' => 'sessions#show2'
      get 'streams/:id' => 'streams#show'
      get 'autocomplete/tags' => 'autocomplete#tags'
    end

    namespace :v3 do
      resource :app_config, only: %i[show], controller: 'app_config'
      resources :fixed_streams, only: %i[show]
      resources :station_streams, only: %i[show] do
        collection { get :export }
      end
      resources :fixed_measurements, only: %i[index]
      resources :station_measurements, only: %i[index]
      resources :fixed_stream_daily_averages, only: %i[index]
      resources :station_stream_daily_averages, only: %i[index]
      resources :threshold_sets, only: %i[index]
      resources :sessions, only: %i[index]
      get 'timelapse' => 'fixed_stream_clusters#index'
      get 'explore/map' => 'explore#map'
      get 'explore/stations/:uuid' => 'explore#station'
      get 'explore/stations/:uuid/measurements' => 'explore#measurements'
      resources :fixed_sessions, only: %i[index show create destroy], param: :uuid do
        patch '/', action: :update, on: :member
        post 'finish', action: :finish, on: :member
        resources :measurements, only: %i[index create], module: :fixed_sessions
        # PUT only, no PATCH: the body replaces the whole set, which PATCH
        # would misdescribe.
        get 'threshold_alerts', to: 'fixed_sessions/threshold_alerts#show'
        put 'threshold_alerts', to: 'fixed_sessions/threshold_alerts#update'
      end
      # A government station, by `stations.uuid` — the uuid the explore
      # endpoints hand out.
      resources :stations, only: [], param: :uuid do
        get 'threshold_alerts', to: 'stations/threshold_alerts#show'
        put 'threshold_alerts', to: 'stations/threshold_alerts#update'
      end
      # Keyed by mac_address. The constraint lets an id carry dots, which the
      # default segment pattern would read as a format extension; custom
      # integrations may send any stable id (see CreateFixedSessionContract).
      resources :devices, only: %i[index], param: :mac_address do
        patch '/', action: :update, on: :member, constraints: { mac_address: %r{[^/]+} }
      end
      # `order` is a collection route, matched before the `{uuid}` member one.
      resources :favorites, only: %i[index destroy], param: :uuid do
        put 'order', action: :order, on: :collection
        put '/', action: :update, on: :member
      end
      resources :mobile_sessions, only: %i[index show create destroy], param: :uuid do
        patch '/', action: :update, on: :member
        post 'finish', action: :finish, on: :member
        resources :measurements, only: %i[index create], module: :mobile_sessions
        resources :notes, only: %i[index create destroy], module: :mobile_sessions do
          patch '/', action: :update, on: :member
        end
      end
    end

    get 'measurements' => 'measurements#index'

    resources :short_url, only: %i[create]

    get 'autocomplete/usernames' => 'autocomplete#usernames'
  end

  get '*path',
      to: 'client_app#index',
      constraints: ->(req) { req.path.exclude?('/rails/active_storage') }
end
