{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;
  
  # Element Web configuration
  elementConfig = pkgs.writeText "element-config.json" (builtins.toJSON {
    default_server_config = {
      "m.homeserver" = {
        base_url = "https://${cfg.domain}";
        server_name = cfg.domain;
      };
      "m.identity_server" = {
        base_url = "";
      };
    };
    disable_custom_urls = false;
    disable_guests = true;
    disable_login_language_selector = false;
    disable_3pid_login = false;
    brand = "Element";
    default_country_code = "US";
    show_labs_settings = cfg.element.showLabsSettings;
    features = {
      feature_video_rooms = true;
      feature_group_calls = true;
      feature_element_call_video_rooms = true;
      feature_new_device_manager = true;
      feature_wysiwyg_composer = true;
    };
    default_federate = true;
    default_theme = cfg.element.defaultTheme;
    room_directory = {
      servers = [ cfg.domain "matrix.org" ];
    };
    setting_defaults = {
      breadcrumbs = true;
      "MessageComposerInput.autoReplaceEmoji" = true;
      sendTypingNotifications = true;
      showTypingNotifications = true;
      showReadReceipts = true;
      showJoinLeaves = false;
      urlPreviewsEnabled = true;
    };
    sso_redirect_options = {
      immediate = false;
      on_welcome_page = true;
    };
  });

  # Well-known client response
  wellKnownClient = pkgs.writeText "matrix-client" (builtins.toJSON {
    "m.homeserver" = {
      base_url = "https://${cfg.domain}";
    };
    "org.matrix.msc3575.proxy" = {
      url = "https://${cfg.domain}";
    };
  });

  # Well-known server response
  wellKnownServer = pkgs.writeText "matrix-server" (builtins.toJSON {
    "m.server" = "${cfg.domain}:443";
  });

in {
  config = mkIf cfg.enable {
    # Nginx
    services.nginx = {
      enable = true;
      
      # Performance settings
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;

      # Rate limiting zones
      appendHttpConfig = ''
        limit_req_zone $binary_remote_addr zone=matrix_login:10m rate=1r/s;
        limit_req_zone $binary_remote_addr zone=matrix_register:10m rate=1r/m;
        limit_req_zone $binary_remote_addr zone=matrix_api:10m rate=20r/s;
        limit_req_zone $binary_remote_addr zone=matrix_media:10m rate=10r/s;
        limit_req_zone $binary_remote_addr zone=matrix_federation:10m rate=50r/s;
        limit_conn_zone $binary_remote_addr zone=conn_limit:10m;
      '';

      virtualHosts = {
        # Main Matrix server
        "${cfg.domain}" = {
          enableACME = !cfg.enableCloudflared;
          forceSSL = true;
          
          # Default: redirect to Element
          locations."= /".return = "302 /element/";

          # Element Web
          locations."/element" = mkIf cfg.element.enable {
            alias = "${pkgs.element-web}/";
            index = "index.html";
            extraConfig = ''
              add_header Cache-Control "public, max-age=3600";
            '';
          };

          locations."/element/config.json" = mkIf cfg.element.enable {
            alias = elementConfig;
            extraConfig = ''
              default_type application/json;
              add_header Cache-Control "no-cache";
            '';
          };

          # Well-known endpoints
          locations."= /.well-known/matrix/client" = {
            alias = wellKnownClient;
            extraConfig = ''
              default_type application/json;
              add_header Access-Control-Allow-Origin * always;
              add_header Access-Control-Allow-Methods "GET, OPTIONS" always;
              add_header Access-Control-Allow-Headers "Origin, X-Requested-With, Content-Type, Accept, Authorization" always;
            '';
          };

          locations."= /.well-known/matrix/server" = {
            alias = wellKnownServer;
            extraConfig = ''
              default_type application/json;
            '';
          };

          # Synapse client API
          locations."/_matrix/client" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_api burst=50 nodelay;
              client_max_body_size ${cfg.resources.synapse.maxUploadSize};
            '';
          };

          # Login endpoint with stricter rate limiting
          locations."~ ^/_matrix/client/(r0|v3)/login$" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_login burst=3 nodelay;
            '';
          };

          # Registration with very strict rate limiting
          locations."~ ^/_matrix/client/(r0|v3)/register" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_register burst=2 nodelay;
            '';
          };

          # Sync endpoint with longer timeout
          locations."~ ^/_matrix/client/(r0|v3|unstable)/sync" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_api burst=50 nodelay;
              proxy_read_timeout 600s;
            '';
          };

          # Media
          locations."/_matrix/media" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_media burst=100 nodelay;
              client_max_body_size ${cfg.resources.synapse.maxUploadSize};
            '';
          };

          # Federation
          locations."/_matrix/federation" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_federation burst=100 nodelay;
              client_max_body_size 50M;
            '';
          };

          locations."/_matrix/key" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_federation burst=50 nodelay;
            '';
          };

          # SSO callbacks
          locations."/_synapse/client/oidc/callback" = mkIf cfg.enableAuthelia {
            proxyPass = "http://127.0.0.1:8008";
          };

          locations."/_synapse/client/pick_idp" = mkIf cfg.enableAuthelia {
            proxyPass = "http://127.0.0.1:8008";
          };

          locations."/_synapse/client/pick_username" = mkIf cfg.enableAuthelia {
            proxyPass = "http://127.0.0.1:8008";
          };

          # Health check
          locations."= /health" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              access_log off;
            '';
          };

          # Block admin API from public
          locations."/_synapse/admin".return = "404";
        };

        # Federation port
        "${cfg.domain}:8448" = mkIf cfg.enableFederation {
          enableACME = !cfg.enableCloudflared;
          forceSSL = true;
          
          locations."/_matrix/federation" = {
            proxyPass = "http://127.0.0.1:8008";
            extraConfig = ''
              limit_req zone=matrix_federation burst=100 nodelay;
              client_max_body_size 50M;
            '';
          };

          locations."/_matrix/key" = {
            proxyPass = "http://127.0.0.1:8008";
          };

          locations."/".return = "404";
        };

        # Authelia SSO
        "auth.${cfg.domain}" = mkIf cfg.enableAuthelia {
          enableACME = !cfg.enableCloudflared;
          forceSSL = true;

          locations."/" = {
            proxyPass = "http://127.0.0.1:9091";
            extraConfig = ''
              proxy_set_header X-Forwarded-Proto $scheme;
              proxy_set_header X-Forwarded-Host $host;
              proxy_set_header X-Forwarded-Uri $request_uri;
              proxy_buffering off;
            '';
          };

          locations."/api/oidc" = {
            proxyPass = "http://127.0.0.1:9091";
            extraConfig = ''
              proxy_set_header X-Forwarded-Proto $scheme;
              proxy_set_header X-Forwarded-Host $host;
              add_header Access-Control-Allow-Origin * always;
              add_header Access-Control-Allow-Methods "GET, POST, OPTIONS" always;
              add_header Access-Control-Allow-Headers "Origin, X-Requested-With, Content-Type, Accept, Authorization" always;
            '';
          };

          locations."= /jwks.json" = {
            proxyPass = "http://127.0.0.1:9091";
          };

          locations."= /.well-known/openid-configuration" = {
            proxyPass = "http://127.0.0.1:9091/api/oidc/.well-known/openid-configuration";
          };
        };

        # Admin interface (localhost only)
        "localhost:8443" = {
          listen = [{ addr = "127.0.0.1"; port = 8443; ssl = true; }];
          sslCertificate = "/var/lib/matrix/certs/admin.crt";
          sslCertificateKey = "/var/lib/matrix/certs/admin.key";

          locations."/" = {
            root = pkgs.writeTextDir "index.html" ''
              <!DOCTYPE html>
              <html>
              <head><title>Matrix Admin</title>
              <style>
                body { font-family: system-ui; max-width: 800px; margin: 50px auto; padding: 20px; background: #1a1a2e; color: #eee; }
                h1 { color: #00d4ff; }
                a { color: #00d4ff; }
                ul { line-height: 2; }
                .warning { background: #ff6b6b22; border-left: 4px solid #ff6b6b; padding: 10px; margin: 20px 0; }
              </style>
              </head>
              <body>
              <h1>Matrix Admin Panel</h1>
              <div class="warning">This interface is only accessible from localhost</div>
              <ul>
                <li><a href="/_synapse/admin/v1/server_version">Synapse Admin API</a></li>
                <li><a href="/metrics">Prometheus Metrics</a></li>
                ${optionalString cfg.enableMonitoring ''<li><a href="/grafana/">Grafana</a></li>''}
              </ul>
              </body>
              </html>
            '';
          };

          locations."/_synapse/admin" = {
            proxyPass = "http://127.0.0.1:8008";
          };

          locations."/metrics" = {
            proxyPass = "http://127.0.0.1:9000/_synapse/metrics";
          };

          locations."/grafana/" = mkIf cfg.enableMonitoring {
            proxyPass = "http://127.0.0.1:3000/";
          };
        };
      };
    };

    # Generate self-signed cert for admin interface
    systemd.services.matrix-admin-cert = {
      description = "Generate Matrix admin self-signed certificate";
      wantedBy = [ "nginx.service" ];
      before = [ "nginx.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        CERT_DIR="${cfg.dataDir}/certs"
        mkdir -p "$CERT_DIR"
        
        if [ ! -f "$CERT_DIR/admin.crt" ]; then
          ${pkgs.openssl}/bin/openssl req -x509 -nodes -newkey rsa:4096 \
            -keyout "$CERT_DIR/admin.key" \
            -out "$CERT_DIR/admin.crt" \
            -days 365 \
            -subj "/CN=localhost"
          chmod 600 "$CERT_DIR/admin.key"
          chmod 644 "$CERT_DIR/admin.crt"
        fi
      '';
    };

    # ACME for Let's Encrypt
    security.acme = mkIf (!cfg.enableCloudflared) {
      acceptTerms = true;
      defaults.email = cfg.adminEmail;
    };
  };
}
