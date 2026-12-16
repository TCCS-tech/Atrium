Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "healthz" => "rails/health#show"
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
  mount ActiveStorageDB::Engine => "/active_storage_db"

  root "sessions#new"

  get "/privacy", to: "legal#privacy", as: :privacy
  get "/terms", to: "legal#terms", as: :terms
  get "/sms-opt-in", to: "legal#sms_opt_in", as: :sms_opt_in

  resource :session, only: %i[new destroy] do
    post :enter_kiosk_mode
  end
  get "/access_pending", to: "access_pending#show", as: :access_pending
  match "/api/auth/callback/google", to: "sessions#google_auth", via: %i[get post]
  get "/api/auth/callback/blackbaud", to: "admin/tools/blackbaud_authorizations#callback", as: :blackbaud_oauth_callback
  get "/callback", to: "admin/tools/blackbaud_authorizations#callback" if Rails.env.development? || Rails.env.test?
  match "/auth/:provider/callback", to: "sessions#google_auth", via: %i[get post]
  get "/auth/failure", to: "sessions#failure"
  post "/dev_login", to: "sessions#dev_login", as: :dev_login

  namespace :kiosk do
    root "home#show"
    resources :check_ins, only: %i[new create]
    resources :phone_check_ins, only: %i[new create]
    resources :registrations, only: %i[new create]
    resources :visits, only: %i[show] do
      resource :auto_checkout, only: %i[update destroy], module: :visits
    end
    resources :check_outs, only: %i[new create]
    resources :scan_telemetry, only: %i[create]
    resource :license_frame_check, only: %i[create]
  end

  namespace :api do
    get "print_jobs/stream", to: "print_job_streams#show"
    post "print_jobs/claim", to: "print_jobs#claim"
    post "print_jobs/:id/complete", to: "print_jobs#complete"
  end

  resources :visits, only: [] do
    resource :badge, only: %i[show create], module: :visits
  end

  get "/alerts/:token", to: "security_alerts#show", as: :security_alert

  resource :kiosk_admin, only: %i[show update], controller: "admin/kiosk_admins"

  namespace :admin do
    root "dashboard#show"
    resources :visits, only: %i[index show] do
      resource :override, only: %i[create], module: :visits
      resource :denial, only: %i[create], module: :visits
      resource :checkout, only: %i[create], module: :visits
    end
    resources :visitors, only: %i[index new create show edit update destroy] do
      resource :badge_photo, only: %i[create], module: :visitors
    end
    resources :blacklist_entries
    resources :security_contacts, only: %i[create destroy]
    resources :sms_broadcasts, only: %i[index create]
    resource :tools, only: %i[show] do
      resource :id_scan, only: %i[show], module: :tools
      resource :photo_crop, only: %i[show create update], module: :tools
      resource :screening, only: %i[create], module: :tools
      resource :print_test, only: %i[create], module: :tools
      resource :settings, only: %i[update], module: :tools
      resource :oneroster_sync, only: %i[create], module: :tools
      resource :blackbaud_import, only: %i[show create], module: :tools do
        resource :authorization, only: %i[create destroy], controller: "blackbaud_authorizations"
      end
      resources :scan_telemetry, only: %i[index], module: :tools do
        delete :destroy_all, on: :collection
      end
    end
  end
end
