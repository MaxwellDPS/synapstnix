{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.services.matrix-stack;
  
  # Falco custom rules for Matrix
  matrixRules = pkgs.writeText "matrix_rules.yaml" ''
    # Matrix Synapse Falco Rules
    
    - macro: matrix_services
      condition: >
        (proc.name in (python, python3, postgres, redis-server, nginx, 
         authelia, cloudflared, turnserver))

    - macro: synapse_process
      condition: proc.name in (python, python3) and proc.cmdline contains "synapse"

    - list: matrix_sensitive_files
      items:
        - /var/lib/matrix/secrets
        - /var/lib/matrix/synapse/*.signing.key
        - /var/lib/authelia/configuration.yml
        - /var/lib/authelia/users_database.yml
        - /var/lib/authelia/oidc.pem

    - list: suspicious_network_tools
      items: [nc, ncat, netcat, nmap, masscan, tcpdump, wireshark, tshark]

    # Rules
    - rule: Unexpected Process Accessing Matrix Secrets
      desc: Detect unauthorized access to Matrix secrets
      condition: >
        open_read and
        fd.name pmatch (matrix_sensitive_files) and
        not proc.name in (python, python3, authelia, nginx)
      output: >
        Unauthorized access to Matrix secrets 
        (user=%user.name file=%fd.name command=%proc.cmdline)
      priority: CRITICAL
      tags: [matrix, secrets]

    - rule: Write to Synapse Signing Key
      desc: Detect write attempts to Synapse signing key
      condition: >
        open_write and
        fd.name endswith ".signing.key"
      output: >
        Write attempt to Synapse signing key 
        (user=%user.name file=%fd.name command=%proc.cmdline)
      priority: CRITICAL
      tags: [matrix, synapse, keys]

    - rule: Network Tool Executed
      desc: Detect network reconnaissance tools
      condition: >
        spawned_process and
        proc.name in (suspicious_network_tools)
      output: >
        Network tool executed 
        (user=%user.name tool=%proc.name command=%proc.cmdline)
      priority: WARNING
      tags: [matrix, network, reconnaissance]

    - rule: Shell Spawned by Matrix Service
      desc: Detect shells spawned by Matrix services
      condition: >
        spawned_process and
        proc.pname in (python, python3, postgres, redis-server, nginx, authelia) and
        proc.name in (bash, sh, dash, zsh)
      output: >
        Shell spawned by Matrix service 
        (user=%user.name shell=%proc.name parent=%proc.pname command=%proc.cmdline)
      priority: WARNING
      tags: [matrix, shell]

    - rule: Privilege Escalation Attempt
      desc: Detect privilege escalation attempts
      condition: >
        spawned_process and
        proc.name in (sudo, su, doas, pkexec) and
        not user.name = root
      output: >
        Privilege escalation attempt 
        (user=%user.name command=%proc.cmdline)
      priority: CRITICAL
      tags: [matrix, privilege_escalation]

    - rule: Cryptominer Detection
      desc: Detect potential cryptomining processes
      condition: >
        spawned_process and
        (proc.name in (xmrig, minerd, minergate, cpuminer) or
         proc.cmdline contains "stratum+tcp" or
         proc.cmdline contains "mining")
      output: >
        Potential cryptominer detected 
        (user=%user.name command=%proc.cmdline)
      priority: CRITICAL
      tags: [matrix, cryptominer]

    - rule: Database Direct File Access
      desc: Detect direct access to PostgreSQL data files
      condition: >
        open_read and
        fd.directory startswith "/var/lib/postgresql" and
        not proc.name in (postgres, pg_dump, pg_restore)
      output: >
        Direct PostgreSQL file access 
        (user=%user.name file=%fd.name command=%proc.cmdline)
      priority: CRITICAL
      tags: [matrix, postgres, data_access]

    - rule: Authelia Config Modified
      desc: Detect modifications to Authelia configuration
      condition: >
        open_write and
        fd.directory = "/var/lib/authelia" and
        fd.name endswith ".yml"
      output: >
        Authelia configuration modified 
        (user=%user.name file=%fd.name command=%proc.cmdline)
      priority: WARNING
      tags: [matrix, authelia, config]
  '';

  # Main Falco configuration
  falcoConfig = pkgs.writeText "falco.yaml" ''
    rules_file:
      - /etc/falco/falco_rules.yaml
      - /etc/falco/falco_rules.local.yaml
      - /etc/falco/rules.d

    watch_config_files: true
    time_format_iso_8601: true
    
    json_output: true
    json_include_output_property: true
    json_include_tags_property: true
    
    log_stderr: true
    log_syslog: true
    log_level: info
    
    priority: notice
    buffered_outputs: false
    
    syscall_event_drops:
      threshold: 0.1
      actions:
        - log
        - alert
      rate: 0.03333
      max_burst: 1
    
    outputs:
      rate: 1
      max_burst: 1000
    
    syslog_output:
      enabled: true
    
    file_output:
      enabled: true
      keep_alive: false
      filename: /var/log/falco/events.log
    
    stdout_output:
      enabled: true
    
    grpc:
      enabled: true
      bind_address: "unix:///var/run/falco/falco.sock"
      threadiness: 0
    
    grpc_output:
      enabled: true
    
    engine:
      kind: modern_ebpf
      ebpf:
        buf_size_preset: 4
    
    metrics:
      enabled: true
      interval: 1h
      output_rule: true
      rules_counters_enabled: true
      resource_utilization_enabled: true
  '';

in {
  config = mkIf cfg.enable {
    # System hardening
    security.protectKernelImage = mkIf cfg.security.enableHardening true;
    security.lockKernelModules = mkIf cfg.security.enableHardening false; # Needed for Falco
    
    boot.kernel.sysctl = mkIf cfg.security.enableHardening {
      # Network hardening
      "net.ipv4.conf.all.rp_filter" = 1;
      "net.ipv4.conf.default.rp_filter" = 1;
      "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;
      "net.ipv4.conf.all.accept_source_route" = 0;
      "net.ipv4.conf.default.accept_source_route" = 0;
      "net.ipv4.tcp_syncookies" = 1;
      "net.ipv4.tcp_max_syn_backlog" = 65535;
      
      # Memory hardening
      "kernel.randomize_va_space" = 2;
      "kernel.kptr_restrict" = 1;
      "kernel.dmesg_restrict" = 1;
      
      # File system hardening
      "fs.protected_hardlinks" = 1;
      "fs.protected_symlinks" = 1;
      "fs.suid_dumpable" = 0;
    };

    # Falco runtime security
    services.falco = mkIf cfg.security.enableFalco {
      enable = true;
      
      settings = {
        rules_file = [
          "/etc/falco/falco_rules.yaml"
          "/etc/falco/rules.d/matrix_rules.yaml"
        ];
        
        json_output = true;
        log_level = "info";
        priority = "notice";
        
        file_output = {
          enabled = true;
          filename = "/var/log/falco/events.log";
        };
        
        syslog_output.enabled = true;
        stdout_output.enabled = true;
        
        grpc = {
          enabled = true;
          bind_address = "unix:///var/run/falco/falco.sock";
        };
        
        grpc_output.enabled = true;
      };
    };

    # Deploy Matrix rules for Falco
    systemd.services.falco-matrix-rules = mkIf cfg.security.enableFalco {
      description = "Deploy Falco Matrix rules";
      wantedBy = [ "falco.service" ];
      before = [ "falco.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        mkdir -p /etc/falco/rules.d
        cp ${matrixRules} /etc/falco/rules.d/matrix_rules.yaml
        chmod 644 /etc/falco/rules.d/matrix_rules.yaml
        
        mkdir -p /var/log/falco
        mkdir -p /var/run/falco
      '';
    };

    # Falco log rotation
    services.logrotate.settings.falco = mkIf cfg.security.enableFalco {
      files = "/var/log/falco/*.log";
      frequency = "daily";
      rotate = 7;
      compress = true;
      delaycompress = true;
      missingok = true;
      notifempty = true;
    };

    # Fail2ban for additional protection
    services.fail2ban = mkIf cfg.security.enableHardening {
      enable = true;
      maxretry = 5;
      bantime = "1h";
      
      jails = {
        nginx-http-auth = {
          settings = {
            enabled = true;
            filter = "nginx-http-auth";
            port = "http,https";
            logpath = "/var/log/nginx/error.log";
          };
        };
        
        matrix-synapse = {
          settings = {
            enabled = true;
            port = "http,https,8448";
            logpath = "/var/lib/matrix/synapse/homeserver.log";
            maxretry = 10;
            findtime = "10m";
            bantime = "1h";
          };
          filter = {
            Definition = {
              failregex = ''^.*Failed password login.*<HOST>.*$'';
            };
          };
        };
      };
    };

    # Automatic security updates
    system.autoUpgrade = mkIf cfg.security.enableHardening {
      enable = true;
      allowReboot = false;
      dates = "04:00";
    };

    # Audit logging
    security.auditd.enable = mkIf cfg.security.enableHardening true;
    security.audit = mkIf cfg.security.enableHardening {
      enable = true;
      rules = [
        "-w ${cfg.dataDir}/secrets -p rwxa -k matrix_secrets"
        "-w /var/lib/authelia -p rwxa -k authelia_config"
        "-w /etc/nginx -p rwxa -k nginx_config"
      ];
    };

    # Security monitoring dashboard script
    environment.systemPackages = mkIf cfg.security.enableFalco [
      (pkgs.writeShellScriptBin "matrix-security-status" ''
        echo "Matrix Security Status"
        echo "======================"
        echo ""
        
        echo "Falco Status:"
        systemctl status falco --no-pager | head -5
        echo ""
        
        echo "Recent Security Events (last 10):"
        if [ -f /var/log/falco/events.log ]; then
          tail -10 /var/log/falco/events.log | ${pkgs.jq}/bin/jq -r '.output // .msg'
        else
          echo "No events logged yet"
        fi
        echo ""
        
        echo "Fail2ban Status:"
        ${pkgs.fail2ban}/bin/fail2ban-client status 2>/dev/null || echo "Not running"
        echo ""
        
        echo "Audit Events (last 5):"
        ${pkgs.audit}/bin/ausearch -k matrix_secrets --format text 2>/dev/null | tail -5 || echo "No audit events"
      '')
    ];
  };
}
