{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;

  # Cloudflared configuration
  cloudflaredConfig = pkgs.writeText "cloudflared-config.yml" ''
    tunnel: ${cfg.cloudflared.tunnelId}
    credentials-file: ${toString cfg.cloudflared.credentialsFile}

    metrics: 127.0.0.1:9126

    retries: 5
    grace-period: 30s
    protocol: auto
    loglevel: info

    ingress:
      ${optionalString cfg.enableAuthelia ''
      - hostname: auth.${cfg.domain}
        service: http://127.0.0.1:9091
        originRequest:
          connectTimeout: 30s
          tcpKeepAlive: 30s
          keepAliveConnections: 10
          keepAliveTimeout: 90s
      ''}
      - hostname: ${cfg.domain}
        service: http://127.0.0.1:80
        originRequest:
          connectTimeout: 30s
          tcpKeepAlive: 30s
          keepAliveConnections: 100
          keepAliveTimeout: 90s
          http2Origin: true
      - service: http_status:404
  '';

in {
  config = mkIf (cfg.enable && cfg.enableCloudflared && cfg.cloudflared.tunnelId != null) {
    # Cloudflared service
    systemd.services.cloudflared = {
      description = "Cloudflare Tunnel";
      after = [ "network.target" "nginx.service" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --config ${cloudflaredConfig} run";
        Restart = "always";
        RestartSec = "5s";
        
        # Security
        User = "cloudflared";
        Group = "cloudflared";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadOnlyPaths = [ "/etc" ];
      };
    };

    # Cloudflared user
    users.users.cloudflared = {
      isSystemUser = true;
      group = "cloudflared";
      home = "/var/lib/cloudflared";
    };
    users.groups.cloudflared = {};

    # Add to Prometheus monitoring
    services.prometheus.scrapeConfigs = mkIf cfg.enableMonitoring [
      {
        job_name = "cloudflared";
        static_configs = [{ targets = [ "localhost:9126" ]; }];
      }
    ];

    # Setup script
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "matrix-tunnel-setup" ''
        echo "Matrix Cloudflare Tunnel Setup"
        echo "=============================="
        echo ""
        echo "Prerequisites:"
        echo "  1. Cloudflare account with domain ${cfg.domain}"
        echo "  2. cloudflared CLI installed locally"
        echo ""
        echo "Steps:"
        echo ""
        echo "1. Login to Cloudflare (on your local machine):"
        echo "   cloudflared tunnel login"
        echo ""
        echo "2. Create tunnel:"
        echo "   cloudflared tunnel create matrix-tunnel"
        echo ""
        echo "3. Note the Tunnel ID and copy credentials:"
        echo "   cloudflared tunnel list"
        echo "   # Copy ~/.cloudflared/<TUNNEL_ID>.json to this server"
        echo ""
        echo "4. Create DNS records:"
        echo "   cloudflared tunnel route dns matrix-tunnel ${cfg.domain}"
        ${optionalString cfg.enableAuthelia ''
        echo "   cloudflared tunnel route dns matrix-tunnel auth.${cfg.domain}"
        ''}
        echo ""
        echo "5. Update NixOS configuration with:"
        echo "   services.matrix-stack.cloudflared.tunnelId = \"<TUNNEL_ID>\";"
        echo "   services.matrix-stack.cloudflared.credentialsFile = /path/to/credentials.json;"
        echo ""
        echo "6. Rebuild NixOS:"
        echo "   nixos-rebuild switch"
      '')
    ];
  };
}
