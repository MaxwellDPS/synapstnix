{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;
  synapseCfg = config.services.matrix-synapse;
  
  # Read secret from file or use provided value
  secretFile = name: 
    if cfg.secrets.${name} != null
    then cfg.secrets.${name}
    else "$(cat ${cfg.dataDir}/secrets/${name})";

  # Synapse configuration
  synapseExtraConfig = ''
    # Server identification
    server_name: "${cfg.serverName}"
    public_baseurl: "https://${cfg.domain}/"
    serve_server_wellknown: true
    web_client_location: "https://${cfg.domain}/element/"
    admin_contact: "mailto:${cfg.adminEmail}"

    # Listeners
    listeners:
      - port: 8008
        tls: false
        type: http
        x_forwarded: true
        bind_addresses: ['127.0.0.1']
        resources:
          - names: [client, federation]
            compress: false
      - port: 9000
        tls: false
        type: metrics
        bind_addresses: ['127.0.0.1']
      - port: 9093
        tls: false
        type: http
        bind_addresses: ['127.0.0.1']
        resources:
          - names: [replication]
            compress: false

    # Database
    database:
      name: psycopg2
      txn_limit: 10000
      args:
        user: ${cfg.database.user}
        database: ${cfg.database.name}
        host: ${cfg.database.host}
        cp_min: 5
        cp_max: 10

    # Redis
    ${optionalString cfg.redis.enable ''
    redis:
      enabled: true
      host: 127.0.0.1
      port: 6379
    ''}

    # Caching
    caches:
      global_factor: 1.0
      cache_autotuning:
        max_cache_memory_usage: 1024M
        target_cache_memory_usage: ${cfg.resources.synapse.cacheMemory}
        min_cache_ttl: 5m

    event_cache_size: 30K

    # Media
    media_store_path: "${cfg.dataDir}/media"
    uploads_path: "${cfg.dataDir}/uploads"
    max_upload_size: "${cfg.resources.synapse.maxUploadSize}"
    max_image_pixels: 32M
    url_preview_enabled: true
    
    url_preview_ip_range_blacklist:
      - '127.0.0.0/8'
      - '10.0.0.0/8'
      - '172.16.0.0/12'
      - '192.168.0.0/16'
      - '100.64.0.0/10'
      - '169.254.0.0/16'
      - '::1/128'
      - 'fe80::/10'
      - 'fc00::/7'

    dynamic_thumbnails: true

    # Registration
    enable_registration: ${boolToString cfg.enableRegistration}
    registration_requires_token: ${boolToString cfg.registrationRequiresToken}
    enable_registration_without_verification: false

    # Password policy
    password_config:
      enabled: true
      minimum_length: 12
      require_digit: true
      require_lowercase: true
      require_uppercase: true

    ${optionalString cfg.enableAuthelia ''
    # OIDC/SSO
    oidc_providers:
      - idp_id: authelia
        idp_name: "Single Sign-On"
        discover: true
        issuer: "https://auth.${cfg.domain}"
        client_id: "synapse"
        client_secret_path: "${cfg.dataDir}/secrets/authelia_oidc_client"
        scopes: ["openid", "profile", "email", "groups"]
        allow_existing_users: true
        user_mapping_provider:
          config:
            subject_claim: "sub"
            localpart_template: "{{ user.preferred_username }}"
            display_name_template: "{{ user.name or user.preferred_username }}"
            email_template: "{{ user.email }}"

    sso:
      client_whitelist:
        - "https://${cfg.domain}/element/"
      update_profile_information: true
    ''}

    ${optionalString cfg.enableCoturn ''
    # TURN
    turn_uris:
      - "turn:${cfg.domain}:3478?transport=udp"
      - "turn:${cfg.domain}:3478?transport=tcp"
      - "turns:${cfg.domain}:5349?transport=udp"
      - "turns:${cfg.domain}:5349?transport=tcp"
    turn_shared_secret_path: "${cfg.dataDir}/secrets/turn_secret"
    turn_user_lifetime: 86400000
    turn_allow_guests: false
    ''}

    # Federation
    allow_public_rooms_over_federation: ${boolToString cfg.enableFederation}
    federation_domain_whitelist: null

    trusted_key_servers:
      - server_name: "matrix.org"
    suppress_key_server_warning: true

    # Presence
    presence:
      enabled: true
      update_interval: 60

    # Rate limiting
    rc_message:
      per_second: 0.5
      burst_count: 15

    rc_login:
      address:
        per_second: 0.2
        burst_count: 5
      account:
        per_second: 0.2
        burst_count: 5

    rc_federation:
      window_size: 1000
      sleep_limit: 10
      sleep_delay: 500
      reject_limit: 50
      concurrent: 3

    # Security
    trusted_proxies:
      ${concatMapStrings (p: "- '${p}'\n      ") cfg.security.trustedProxies}

    # Metrics
    enable_metrics: true
    
    # Rooms
    default_room_version: "11"
    
    # Background tasks
    run_background_tasks_on: master

    # Experimental
    experimental_features:
      msc3266_enabled: true
      msc3575_enabled: true
  '';

in {
  config = mkIf cfg.enable {
    # Matrix Synapse service
    services.matrix-synapse = {
      enable = true;
      
      settings = {
        server_name = cfg.serverName;
        public_baseurl = "https://${cfg.domain}/";
        
        registration_shared_secret_path = "${cfg.dataDir}/secrets/registration_secret";
        macaroon_secret_key_path = "${cfg.dataDir}/secrets/macaroon_secret";
        form_secret_path = "${cfg.dataDir}/secrets/form_secret";
        
        signing_key_path = "${cfg.dataDir}/synapse/${cfg.domain}.signing.key";
        
        # Basic settings - rest in extraConfigFiles
        enable_registration = cfg.enableRegistration;
        
        database = {
          name = "psycopg2";
          args = {
            user = cfg.database.user;
            database = cfg.database.name;
            host = cfg.database.host;
          };
        };

        listeners = [
          {
            port = 8008;
            bind_addresses = [ "127.0.0.1" ];
            type = "http";
            tls = false;
            x_forwarded = true;
            resources = [{
              names = [ "client" "federation" ];
              compress = false;
            }];
          }
          {
            port = 9000;
            bind_addresses = [ "127.0.0.1" ];
            type = "metrics";
            tls = false;
          }
        ];
      };

      extraConfigFiles = [
        (pkgs.writeText "synapse-extra.yaml" synapseExtraConfig)
      ];
    };

    # Generate signing key
    systemd.services.matrix-synapse-signing-key = {
      description = "Generate Matrix Synapse signing key";
      before = [ "matrix-synapse.service" ];
      wantedBy = [ "matrix-synapse.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "matrix-synapse";
        Group = "matrix-synapse";
      };
      script = ''
        KEY_FILE="${cfg.dataDir}/synapse/${cfg.domain}.signing.key"
        if [ ! -f "$KEY_FILE" ]; then
          ${pkgs.matrix-synapse}/bin/generate_signing_key -o "$KEY_FILE"
          chmod 600 "$KEY_FILE"
        fi
      '';
    };

    # Ensure Synapse starts after PostgreSQL
    systemd.services.matrix-synapse = {
      after = [ "postgresql.service" "matrix-secrets-init.service" ];
      requires = [ "postgresql.service" ];
      serviceConfig = {
        # Security hardening
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [
          cfg.dataDir
          "/var/lib/matrix-synapse"
        ];
      };
    };
  };
}
