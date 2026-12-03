Rails.application.config.middleware.use OmniAuth::Builder do
  provider :google_oauth2,
    ENV["GOOGLE_CLIENT_ID"],
    ENV["GOOGLE_CLIENT_SECRET"],
    {
      callback_path: "/api/auth/callback/google",
      scope: "email,profile",
      prompt: "select_account",
      hd: ENV.fetch("ALLOWED_GOOGLE_DOMAIN", "tccs.org").presence
    }.compact
end

OmniAuth.config.allowed_request_methods = [ :post ]
OmniAuth.config.silence_get_warning = true
