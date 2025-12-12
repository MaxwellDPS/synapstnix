{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;

in {
  config = mkIf (cfg.enable && cfg.enableCoturn) {
    services.coturn = {
      enable = true;
      
      # Use auth secret from file
      use-auth-secret = true;
      static-auth-secret-file = "${cfg.dataDir}/secrets/turn_secret";
      
      realm = cfg.domain;
      
      # Listening ports
      listening-port = 3478;
      tls-listening-port = 5349;
      alt-listening-port = 3479;
      alt-tls-listening-port = 5350;
      
      # Relay ports
      min-port = 49152;
      max-port = 65535;
      
      # TLS configuration
      cert = "${cfg.dataDir}/certs/turn.crt";
      pkey = "${cfg.dataDir}/certs/turn.key";
      
      # Security
      no-multicast-peers = true;
      
      # Denied peer IPs (private networks)
      denied-peer-ips = [
        "0.0.0.0-0.255.255.255"
        "10.0.0.0-10.255.255.255"
        "100.64.0.0-100.127.255.255"
        "127.0.0.0-127.255.255.255"
        "169.254.0.0-169.254.255.255"
        "172.16.0.0-172.31.255.255"
        "192.0.0.0-192.0.0.255"
        "192.0.2.0-192.0.2.255"
        "192.88.99.0-192.88.99.255"
        "192.168.0.0-192.168.255.255"
        "198.18.0.0-198.19.255.255"
        "198.51.100.0-198.51.100.255"
        "203.0.113.0-203.0.113.255"
        "240.0.0.0-255.255.255.255"
      ];
      
      extraConfig = ''
        # Performance
        proc-quota=60
        stale-nonce=600
        
        # Logging
        log-file=stdout
        verbose
        
        # TLS settings
        no-tlsv1
        no-tlsv1_1
        cipher-list=ECDHE-RSA-AES256-GCM-SHA512:DHE-RSA-AES256-GCM-SHA512:ECDHE-RSA-AES256-GCM-SHA384:DHE-RSA-AES256-GCM-SHA384
        ec-curve-name=secp384r1
        dh2066
        
        server-name=${cfg.domain}
        
        # Fingerprint for TURN messages
        fingerprint
      '';
    };

    # Generate TURN certificate
    systemd.services.coturn-cert = {
      description = "Generate Coturn TLS certificate";
      wantedBy = [ "coturn.service" ];
      before = [ "coturn.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        CERT_DIR="${cfg.dataDir}/certs"
        mkdir -p "$CERT_DIR"
        
        if [ ! -f "$CERT_DIR/turn.crt" ]; then
          ${pkgs.openssl}/bin/openssl req -x509 -nodes -newkey rsa:2048 \
            -keyout "$CERT_DIR/turn.key" \
            -out "$CERT_DIR/turn.crt" \
            -days 365 \
            -subj "/CN=turn.${cfg.domain}"
          chmod 600 "$CERT_DIR/turn.key"
          chmod 644 "$CERT_DIR/turn.crt"
          chown turnserver:turnserver "$CERT_DIR/turn.key" "$CERT_DIR/turn.crt"
        fi
      '';
    };

    # Ensure coturn can read the secret
    systemd.services.coturn = {
      after = [ "matrix-secrets-init.service" "coturn-cert.service" ];
      serviceConfig = {
        # Security hardening
        NoNewPrivileges = true;
        PrivateTmp = true;
      };
    };

    # TURN testing tool
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "turn-test" ''
        TURN_SECRET=$(cat ${cfg.dataDir}/secrets/turn_secret)
        USERNAME="test_$(date +%s)"
        TIMESTAMP=$(($(date +%s) + 86400))
        TURN_USERNAME="$TIMESTAMP:$USERNAME"
        TURN_PASSWORD=$(echo -n "$TURN_USERNAME" | ${pkgs.openssl}/bin/openssl dgst -sha1 -hmac "$TURN_SECRET" -binary | ${pkgs.coreutils}/bin/base64)
        
        echo "TURN Server Test Credentials"
        echo "============================"
        echo ""
        echo "Server: ${cfg.domain}"
        echo "Port: 3478 (TCP/UDP)"
        echo "TLS Port: 5349 (TCP/UDP)"
        echo ""
        echo "Credentials (valid 24h):"
        echo "  Username: $TURN_USERNAME"
        echo "  Password: $TURN_PASSWORD"
        echo ""
        echo "Test at: https://webrtc.github.io/samples/src/content/peerconnection/trickle-ice/"
      '')
    ];
  };
}
