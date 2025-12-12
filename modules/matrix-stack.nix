{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;
  
  # Generate secrets if not provided
  generateSecret = name: length:
    if cfg.secrets.${name} != null
    then cfg.secrets.${name}
    else "$(head -c ${toString length} /dev/urandom | base64 | tr -d '/+=' | head -c ${toString length})";

in {
  imports = [
    ./matrix-synapse.nix
    ./matrix-nginx.nix
    ./matrix-authelia.nix
    ./matrix-coturn.nix
    ./matrix-monitoring.nix
    ./matrix-security.nix
    ./matrix-cloudflared.nix
  ];

  options.services.matrix-stack = {
    enable = mkEnableOption "Matrix Synapse full stack";

    domain = mkOption {
      type = types.str;
      example = "matrix.example.com";
      description = "Primary domain for the Matrix server";
    };

    serverName = mkOption {
      type = types.str;
      default = cfg.domain;
      description = "Matrix server name (usually same as domain)";
    };

    dataDir = mkOption {
      type = types.path;
      default = "/var/lib/matrix";
      description = "Base directory for all Matrix data";
    };

    adminEmail = mkOption {
      type = types.str;
      default = "admin@${cfg.domain}";
      description = "Admin contact email";
    };

    # Feature toggles
    enableAuthelia = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Authelia SSO/OIDC";
    };

    enableCoturn = mkOption {
      type = types.bool;
      default = true;
      description = "Enable TURN/STUN server for VoIP";
    };

    enableMonitoring = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Prometheus/Grafana monitoring";
    };

    enableCloudflared = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Cloudflare tunnel";
    };

    enableFederation = mkOption {
      type = types.bool;
      default = true;
      description = "Enable Matrix federation";
    };

    enableRegistration = mkOption {
      type = types.bool;
      default = false;
      description = "Enable public registration";
    };

    registrationRequiresToken = mkOption {
      type = types.bool;
      default = true;
      description = "Require registration token";
    };

    # Security options
    security = {
      enableGvisor = mkOption {
        type = types.bool;
        default = true;
        description = "Enable gVisor container runtime (where applicable)";
      };

      enableFalco = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Falco runtime security monitoring";
      };

      enableHardening = mkOption {
        type = types.bool;
        default = true;
        description = "Enable system hardening";
      };

      trustedProxies = mkOption {
        type = types.listOf types.str;
        default = [ "127.0.0.1" "::1" ];
        description = "Trusted proxy IP addresses";
      };
    };

    # Database configuration
    database = {
      host = mkOption {
        type = types.str;
        default = "/run/postgresql";
        description = "PostgreSQL host (socket path or hostname)";
      };

      name = mkOption {
        type = types.str;
        default = "synapse";
        description = "Database name";
      };

      user = mkOption {
        type = types.str;
        default = "synapse";
        description = "Database user";
      };

      createLocally = mkOption {
        type = types.bool;
        default = true;
        description = "Create PostgreSQL database locally";
      };

      maxConnections = mkOption {
        type = types.int;
        default = 100;
        description = "Maximum database connections";
      };
    };

    # Redis configuration
    redis = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Redis for caching";
      };

      createLocally = mkOption {
        type = types.bool;
        default = true;
        description = "Create Redis instance locally";
      };

      maxMemory = mkOption {
        type = types.str;
        default = "256mb";
        description = "Redis maximum memory";
      };
    };

    # Secrets (should be provided via sops-nix or agenix in production)
    secrets = {
      registrationSharedSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Synapse registration shared secret";
      };

      macaroonSecretKey = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Synapse macaroon secret key";
      };

      formSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Synapse form secret";
      };

      turnSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "TURN server shared secret";
      };

      autheliaJwtSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Authelia JWT secret";
      };

      autheliaSessionSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Authelia session secret";
      };

      autheliaStorageKey = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Authelia storage encryption key";
      };

      autheliaOidcHmacSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Authelia OIDC HMAC secret";
      };

      autheliaOidcClientSecret = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Authelia OIDC client secret for Synapse";
      };

      cloudflaredTunnelToken = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Cloudflare tunnel token";
      };
    };

    # Resource limits
    resources = {
      synapse = {
        maxUploadSize = mkOption {
          type = types.str;
          default = "100M";
          description = "Maximum upload size";
        };

        cacheMemory = mkOption {
          type = types.str;
          default = "512M";
          description = "Synapse cache memory target";
        };
      };
    };

    # Cloudflare tunnel
    cloudflared = {
      tunnelId = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Cloudflare tunnel ID";
      };

      credentialsFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Path to Cloudflare credentials JSON";
      };
    };

    # Element Web
    element = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Enable Element Web client";
      };

      defaultTheme = mkOption {
        type = types.enum [ "light" "dark" ];
        default = "light";
        description = "Default Element theme";
      };

      showLabsSettings = mkOption {
        type = types.bool;
        default = true;
        description = "Show labs settings in Element";
      };
    };
  };

  config = mkIf cfg.enable {
    # Ensure data directories exist
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 root root -"
      "d ${cfg.dataDir}/synapse 0750 matrix-synapse matrix-synapse -"
      "d ${cfg.dataDir}/media 0750 matrix-synapse matrix-synapse -"
      "d ${cfg.dataDir}/uploads 0750 matrix-synapse matrix-synapse -"
      "d ${cfg.dataDir}/secrets 0700 root root -"
    ] ++ optionals cfg.enableAuthelia [
      "d ${cfg.dataDir}/authelia 0750 authelia authelia -"
    ] ++ optionals cfg.enableMonitoring [
      "d ${cfg.dataDir}/prometheus 0750 prometheus prometheus -"
      "d ${cfg.dataDir}/grafana 0750 grafana grafana -"
    ];

    # Generate secrets on first boot
    systemd.services.matrix-secrets-init = {
      description = "Initialize Matrix secrets";
      wantedBy = [ "multi-user.target" ];
      before = [ "matrix-synapse.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        SECRETS_DIR="${cfg.dataDir}/secrets"
        
        generate_secret() {
          local name=$1
          local length=$2
          local file="$SECRETS_DIR/$name"
          
          if [ ! -f "$file" ]; then
            ${pkgs.openssl}/bin/openssl rand -base64 $length | tr -d '/+=' | head -c $length > "$file"
            chmod 600 "$file"
            echo "Generated $name"
          fi
        }
        
        mkdir -p "$SECRETS_DIR"
        chmod 700 "$SECRETS_DIR"
        
        generate_secret "registration_secret" 32
        generate_secret "macaroon_secret" 32
        generate_secret "form_secret" 32
        generate_secret "turn_secret" 32
        ${optionalString cfg.enableAuthelia ''
          generate_secret "authelia_jwt" 64
          generate_secret "authelia_session" 64
          generate_secret "authelia_storage" 64
          generate_secret "authelia_oidc_hmac" 64
          generate_secret "authelia_oidc_client" 32
        ''}
      '';
    };

    # PostgreSQL
    services.postgresql = mkIf cfg.database.createLocally {
      enable = true;
      package = pkgs.postgresql_15;
      
      ensureDatabases = [ cfg.database.name ];
      ensureUsers = [{
        name = cfg.database.user;
        ensureDBOwnership = true;
      }];
      
      settings = {
        max_connections = cfg.database.maxConnections;
        shared_buffers = "256MB";
        effective_cache_size = "768MB";
        maintenance_work_mem = "64MB";
        checkpoint_completion_target = 0.9;
        wal_buffers = "16MB";
        default_statistics_target = 100;
        random_page_cost = 1.1;
        effective_io_concurrency = 200;
        work_mem = "4MB";
        min_wal_size = "1GB";
        max_wal_size = "4GB";
      };

      # Enable LC_COLLATE=C for Synapse
      initdbArgs = [ "--encoding=UTF8" "--locale=C" ];
    };

    # Redis
    services.redis.servers.matrix = mkIf (cfg.redis.enable && cfg.redis.createLocally) {
      enable = true;
      port = 6379;
      bind = "127.0.0.1";
      settings = {
        maxmemory = cfg.redis.maxMemory;
        maxmemory-policy = "volatile-lru";
        tcp-keepalive = 300;
      };
    };

    # Firewall
    networking.firewall = {
      allowedTCPPorts = [ 80 443 8448 ] 
        ++ optionals cfg.enableCoturn [ 3478 5349 ];
      allowedUDPPorts = optionals cfg.enableCoturn [ 3478 5349 ];
      allowedUDPPortRanges = optionals cfg.enableCoturn [
        { from = 49152; to = 65535; }
      ];
    };

    # System packages
    environment.systemPackages = with pkgs; [
      matrix-synapse-tools
      jq
      openssl
      curl
      (callPackage ../packages/admin-tools.nix { inherit cfg; })
    ];

    # Users
    users.users.matrix-synapse = {
      isSystemUser = true;
      group = "matrix-synapse";
      home = "${cfg.dataDir}/synapse";
    };
    users.groups.matrix-synapse = {};

    # NixOS state version
    system.stateVersion = lib.mkDefault "24.05";
  };
}
