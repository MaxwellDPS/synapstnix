{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;
  
  autheliaConfig = pkgs.writeText "authelia-config.yml" ''
    theme: auto
    default_2fa_method: totp

    server:
      address: 'tcp://:9091'
      buffers:
        read: 4096
        write: 4096

    log:
      level: info
      format: text

    telemetry:
      metrics:
        enabled: true
        address: 'tcp://:9959'

    totp:
      disable: false
      issuer: ${cfg.domain}
      algorithm: sha1
      digits: 6
      period: 30
      skew: 1
      secret_size: 32

    webauthn:
      disable: false
      timeout: 60s
      display_name: Matrix Auth
      attestation_conveyance_preference: indirect
      user_verification: preferred

    duo_api:
      disable: true

    authentication_backend:
      password_reset:
        disable: false
      file:
        path: /var/lib/authelia/users_database.yml
        watch: true
        password:
          algorithm: argon2
          argon2:
            variant: argon2id
            iterations: 3
            memory: 65536
            parallelism: 4
            key_length: 32
            salt_length: 16

    password_policy:
      standard:
        enabled: true
        min_length: 12
        max_length: 0
        require_uppercase: true
        require_lowercase: true
        require_number: true
        require_special: false

    access_control:
      default_policy: deny
      rules:
        - domain: auth.${cfg.domain}
          policy: bypass
          resources:
            - '^/api/.*$'
            - '^/.well-known/.*$'
            - '^/jwks.json$'
        - domain: auth.${cfg.domain}
          policy: bypass
          resources:
            - '^/api/oidc/.*$'
        - domain: auth.${cfg.domain}
          policy: two_factor
          subject:
            - 'group:admins'
        - domain: auth.${cfg.domain}
          policy: one_factor

    session:
      name: authelia_session
      same_site: lax
      inactivity: 5m
      expiration: 1h
      remember_me: 1M
      cookies:
        - domain: ${cfg.domain}
          authelia_url: https://auth.${cfg.domain}
          default_redirection_url: https://${cfg.domain}
      redis:
        host: 127.0.0.1
        port: 6379
        database_index: 1

    regulation:
      max_retries: 3
      find_time: 2m
      ban_time: 5m

    storage:
      local:
        path: /var/lib/authelia/db.sqlite3

    notifier:
      disable_startup_check: false
      filesystem:
        filename: /var/lib/authelia/notification.txt

    identity_providers:
      oidc:
        hmac_secret: {{ HMAC_SECRET }}
        jwks:
          - key_id: 'main'
            algorithm: 'RS256'
            use: 'sig'
            key: {{ JWK_KEY }}
        
        enable_client_debug_messages: false
        minimum_parameter_entropy: 8
        
        enforce_pkce: public_clients_only
        enable_pkce_plain_challenge: false
        
        cors:
          endpoints:
            - authorization
            - token
            - revocation
            - introspection
            - userinfo
          allowed_origins_from_client_redirect_uris: true
        
        clients:
          - client_id: 'synapse'
            client_name: 'Matrix Synapse'
            client_secret: {{ CLIENT_SECRET }}
            public: false
            authorization_policy: one_factor
            redirect_uris:
              - 'https://${cfg.domain}/_synapse/client/oidc/callback'
            scopes:
              - openid
              - profile
              - email
              - groups
            userinfo_signed_response_alg: none
            token_endpoint_auth_method: client_secret_post
            
          - client_id: 'element'
            client_name: 'Element Web'
            public: true
            authorization_policy: one_factor
            redirect_uris:
              - 'https://${cfg.domain}/element/'
              - 'https://${cfg.domain}/element/index.html'
            scopes:
              - openid
              - profile
              - email
            userinfo_signed_response_alg: none
            token_endpoint_auth_method: none
  '';

  # Initial users database
  usersDatabase = pkgs.writeText "users_database.yml" ''
    # Authelia Users Database
    # Generate password hashes with: authelia crypto hash generate argon2
    users: {}
  '';

in {
  config = mkIf (cfg.enable && cfg.enableAuthelia) {
    # Authelia user
    users.users.authelia = {
      isSystemUser = true;
      group = "authelia";
      home = "/var/lib/authelia";
    };
    users.groups.authelia = {};

    # Authelia service
    systemd.services.authelia = {
      description = "Authelia Authentication Server";
      after = [ "network.target" "redis-matrix.service" "matrix-secrets-init.service" ];
      wantedBy = [ "multi-user.target" ];
      
      preStart = ''
        # Ensure directories exist
        mkdir -p /var/lib/authelia
        chown authelia:authelia /var/lib/authelia
        
        # Copy users database if not exists
        if [ ! -f /var/lib/authelia/users_database.yml ]; then
          cp ${usersDatabase} /var/lib/authelia/users_database.yml
          chown authelia:authelia /var/lib/authelia/users_database.yml
          chmod 600 /var/lib/authelia/users_database.yml
        fi
        
        # Generate OIDC private key if not exists
        if [ ! -f /var/lib/authelia/oidc.pem ]; then
          ${pkgs.openssl}/bin/openssl genrsa -out /var/lib/authelia/oidc.pem 4096
          chown authelia:authelia /var/lib/authelia/oidc.pem
          chmod 600 /var/lib/authelia/oidc.pem
        fi
        
        # Generate configuration with secrets
        HMAC_SECRET=$(cat ${cfg.dataDir}/secrets/authelia_oidc_hmac)
        CLIENT_SECRET=$(cat ${cfg.dataDir}/secrets/authelia_oidc_client)
        JWK_KEY=$(cat /var/lib/authelia/oidc.pem | sed 's/^/          /')
        
        sed -e "s|{{ HMAC_SECRET }}|$HMAC_SECRET|g" \
            -e "s|{{ CLIENT_SECRET }}|$CLIENT_SECRET|g" \
            -e "s|{{ JWK_KEY }}|$JWK_KEY|g" \
            ${autheliaConfig} > /var/lib/authelia/configuration.yml
        
        chown authelia:authelia /var/lib/authelia/configuration.yml
        chmod 600 /var/lib/authelia/configuration.yml
      '';

      serviceConfig = {
        Type = "simple";
        User = "authelia";
        Group = "authelia";
        ExecStart = "${pkgs.authelia}/bin/authelia --config /var/lib/authelia/configuration.yml";
        Restart = "always";
        RestartSec = "5s";
        
        # Security hardening
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ "/var/lib/authelia" ];
        
        # Environment
        Environment = [
          "AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET_FILE=${cfg.dataDir}/secrets/authelia_jwt"
          "AUTHELIA_SESSION_SECRET_FILE=${cfg.dataDir}/secrets/authelia_session"
          "AUTHELIA_STORAGE_ENCRYPTION_KEY_FILE=${cfg.dataDir}/secrets/authelia_storage"
        ];
      };
    };

    # Authelia admin tool
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "authelia-create-user" ''
        set -e
        
        if [ $# -lt 2 ]; then
          echo "Usage: authelia-create-user <username> <email> [groups]"
          exit 1
        fi
        
        USERNAME="$1"
        EMAIL="$2"
        GROUPS="''${3:-users}"
        USERS_FILE="/var/lib/authelia/users_database.yml"
        
        echo "Creating user: $USERNAME ($EMAIL)"
        read -s -p "Password: " PASSWORD
        echo ""
        
        HASH=$(${pkgs.authelia}/bin/authelia crypto hash generate argon2 --password "$PASSWORD" 2>/dev/null | grep "Digest:" | awk '{print $2}')
        
        if grep -q "^  $USERNAME:" "$USERS_FILE" 2>/dev/null; then
          echo "User $USERNAME already exists!"
          exit 1
        fi
        
        cat >> "$USERS_FILE" << EOF
        $USERNAME:
          displayname: "$USERNAME"
          password: "$HASH"
          email: "$EMAIL"
          groups:
            - $GROUPS
        EOF
        
        echo "User $USERNAME created successfully!"
      '')
    ];

    # Ensure data directory
    systemd.tmpfiles.rules = [
      "d /var/lib/authelia 0750 authelia authelia -"
    ];
  };
}
