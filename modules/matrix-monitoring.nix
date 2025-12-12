{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;

  # Prometheus configuration
  prometheusConfig = {
    global = {
      scrape_interval = "15s";
      evaluation_interval = "15s";
    };
    
    scrape_configs = [
      {
        job_name = "prometheus";
        static_configs = [{ targets = [ "localhost:9090" ]; }];
      }
      {
        job_name = "synapse";
        metrics_path = "/_synapse/metrics";
        static_configs = [{ targets = [ "localhost:9000" ]; }];
      }
      {
        job_name = "nginx";
        static_configs = [{ targets = [ "localhost:9113" ]; }];
      }
      {
        job_name = "node";
        static_configs = [{ targets = [ "localhost:9100" ]; }];
      }
      {
        job_name = "postgres";
        static_configs = [{ targets = [ "localhost:9187" ]; }];
      }
      {
        job_name = "redis";
        static_configs = [{ targets = [ "localhost:9121" ]; }];
      }
    ] ++ optionals cfg.enableAuthelia [
      {
        job_name = "authelia";
        static_configs = [{ targets = [ "localhost:9959" ]; }];
      }
    ] ++ optionals cfg.security.enableFalco [
      {
        job_name = "falco";
        static_configs = [{ targets = [ "localhost:8765" ]; }];
      }
    ];
  };

  # Synapse alert rules
  synapseAlerts = ''
    groups:
      - name: synapse
        rules:
          - alert: SynapseDown
            expr: up{job="synapse"} == 0
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "Synapse is down"

          - alert: SynapseHighCPU
            expr: rate(process_cpu_seconds_total{job="synapse"}[5m]) > 0.9
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Synapse high CPU usage"

          - alert: SynapseHighMemory
            expr: process_resident_memory_bytes{job="synapse"} > 4e9
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Synapse using more than 4GB RAM"

          - alert: SynapseSlowRequests
            expr: histogram_quantile(0.99, rate(synapse_http_server_response_time_seconds_bucket[5m])) > 5
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Synapse 99th percentile latency > 5s"

      - name: infrastructure
        rules:
          - alert: PostgresDown
            expr: up{job="postgres"} == 0
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "PostgreSQL is down"

          - alert: RedisDown
            expr: up{job="redis"} == 0
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "Redis is down"

          - alert: NginxDown
            expr: up{job="nginx"} == 0
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "Nginx is down"

          - alert: HighDiskUsage
            expr: (node_filesystem_size_bytes - node_filesystem_free_bytes) / node_filesystem_size_bytes > 0.85
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Disk usage above 85%"

          - alert: HighMemoryUsage
            expr: (node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes) / node_memory_MemTotal_bytes > 0.9
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Memory usage above 90%"
  '';

in {
  config = mkIf (cfg.enable && cfg.enableMonitoring) {
    # Prometheus
    services.prometheus = {
      enable = true;
      port = 9090;
      listenAddress = "127.0.0.1";
      
      retentionTime = "30d";
      
      globalConfig = prometheusConfig.global;
      scrapeConfigs = prometheusConfig.scrape_configs;
      
      rules = [ synapseAlerts ];
    };

    # Grafana
    services.grafana = {
      enable = true;
      
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = 3000;
          root_url = "https://${cfg.domain}/grafana/";
          serve_from_sub_path = true;
        };
        
        security = {
          admin_user = "admin";
          admin_password = "$__file{${cfg.dataDir}/secrets/grafana_password}";
        };
        
        users.allow_sign_up = false;
        
        auth.anonymous = {
          enabled = false;
        };
      };
      
      provision = {
        enable = true;
        
        datasources.settings.datasources = [
          {
            name = "Prometheus";
            type = "prometheus";
            url = "http://localhost:9090";
            isDefault = true;
          }
        ];
      };
    };

    # Node exporter
    services.prometheus.exporters.node = {
      enable = true;
      port = 9100;
      listenAddress = "127.0.0.1";
      enabledCollectors = [
        "systemd"
        "processes"
        "filesystem"
        "meminfo"
        "netdev"
        "cpu"
        "loadavg"
      ];
    };

    # Nginx exporter
    services.prometheus.exporters.nginx = {
      enable = true;
      port = 9113;
      listenAddress = "127.0.0.1";
      scrapeUri = "http://127.0.0.1:8080/nginx_status";
    };

    # PostgreSQL exporter
    services.prometheus.exporters.postgres = {
      enable = true;
      port = 9187;
      listenAddress = "127.0.0.1";
      runAsLocalSuperUser = true;
    };

    # Redis exporter
    services.prometheus.exporters.redis = {
      enable = true;
      port = 9121;
      listenAddress = "127.0.0.1";
    };

    # Nginx status endpoint
    services.nginx.virtualHosts."localhost:8080" = {
      listen = [{ addr = "127.0.0.1"; port = 8080; }];
      locations."/nginx_status" = {
        extraConfig = ''
          stub_status on;
          access_log off;
          allow 127.0.0.1;
          deny all;
        '';
      };
    };

    # Generate Grafana password
    systemd.services.grafana-password = {
      description = "Generate Grafana admin password";
      wantedBy = [ "grafana.service" ];
      before = [ "grafana.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        if [ ! -f ${cfg.dataDir}/secrets/grafana_password ]; then
          ${pkgs.openssl}/bin/openssl rand -base64 16 > ${cfg.dataDir}/secrets/grafana_password
          chmod 600 ${cfg.dataDir}/secrets/grafana_password
        fi
      '';
    };

    # Data directories
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir}/prometheus 0750 prometheus prometheus -"
      "d ${cfg.dataDir}/grafana 0750 grafana grafana -"
    ];
  };
}
