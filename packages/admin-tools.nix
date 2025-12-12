{ pkgs, lib, cfg ? null, ... }:

pkgs.writeShellScriptBin "matrix-admin" ''
  #!/usr/bin/env bash
  
  # Matrix Synapse Admin Tools
  
  SYNAPSE_URL="http://127.0.0.1:8008"
  DATA_DIR="/var/lib/matrix"
  SECRETS_DIR="$DATA_DIR/secrets"
  
  RED='\033[0;31m'
  GREEN='\033[0;32m'
  YELLOW='\033[1;33m'
  BLUE='\033[0;34m'
  NC='\033[0m'
  
  info() { echo -e "''${GREEN}[INFO]''${NC} $1"; }
  warn() { echo -e "''${YELLOW}[WARN]''${NC} $1"; }
  error() { echo -e "''${RED}[ERROR]''${NC} $1"; exit 1; }
  
  show_help() {
    echo "Matrix Synapse Admin Tools"
    echo ""
    echo "Usage: matrix-admin <command> [options]"
    echo ""
    echo "User Management:"
    echo "  create-user <username>        Create a new Matrix user"
    echo "  create-admin <username>       Create a new Matrix admin"
    echo "  list-users                    List all users"
    echo "  user-info <username>          Get user details"
    echo "  make-admin <username>         Promote to admin"
    echo "  reset-password <username>     Reset user password"
    echo ""
    echo "Registration Tokens:"
    echo "  create-token [uses] [days]    Create registration token"
    echo "  list-tokens                   List all tokens"
    echo "  delete-token <token>          Delete a token"
    echo ""
    echo "Server Management:"
    echo "  status                        Show service status"
    echo "  health                        Detailed health check"
    echo "  logs [service]                Tail service logs"
    echo "  backup                        Create backup"
    echo "  server-info                   Show server info"
    echo ""
    echo "Security:"
    echo "  security-status               Show security status"
    echo "  falco-events [n]              Show recent Falco events"
    echo ""
  }
  
  get_admin_token() {
    if [ -n "$ADMIN_TOKEN" ]; then
      echo "$ADMIN_TOKEN"
    else
      read -p "Admin access token: " -s token
      echo ""
      echo "$token"
    fi
  }
  
  api_call() {
    local method=$1
    local endpoint=$2
    local data=$3
    local token=$(get_admin_token)
    
    if [ -n "$data" ]; then
      ${pkgs.curl}/bin/curl -s -X "$method" \
        -H "Authorization: Bearer $token" \
        -H "Content-Type: application/json" \
        "$SYNAPSE_URL/_synapse/admin$endpoint" \
        -d "$data"
    else
      ${pkgs.curl}/bin/curl -s -X "$method" \
        -H "Authorization: Bearer $token" \
        "$SYNAPSE_URL/_synapse/admin$endpoint"
    fi
  }
  
  create_user() {
    local username=$1
    local admin=''${2:-false}
    
    if [ -z "$username" ]; then
      error "Usage: matrix-admin create-user <username>"
    fi
    
    info "Creating Matrix user: $username (admin: $admin)"
    read -s -p "Password: " password
    echo ""
    
    local reg_secret=$(cat "$SECRETS_DIR/registration_secret")
    
    local nonce=$(${pkgs.curl}/bin/curl -s "$SYNAPSE_URL/_synapse/admin/v1/register" | ${pkgs.jq}/bin/jq -r '.nonce')
    
    local mac=$(echo -n "$nonce\0$username\0$password\0$admin" | \
      ${pkgs.openssl}/bin/openssl dgst -sha1 -hmac "$reg_secret" | awk '{print $2}')
    
    local result=$(${pkgs.curl}/bin/curl -s -X POST \
      -H "Content-Type: application/json" \
      "$SYNAPSE_URL/_synapse/admin/v1/register" \
      -d "{\"nonce\": \"$nonce\", \"username\": \"$username\", \"password\": \"$password\", \"admin\": $admin, \"mac\": \"$mac\"}")
    
    echo "$result" | ${pkgs.jq}/bin/jq .
  }
  
  list_users() {
    api_call GET "/v2/users?limit=100" | ${pkgs.jq}/bin/jq '.users[] | {name: .name, displayname: .displayname, admin: .admin, deactivated: .deactivated}'
  }
  
  create_token() {
    local uses=''${1:-1}
    local days=''${2:-30}
    local expiry_ts=$(($(date +%s) + (days * 86400)))000
    
    api_call POST "/v1/registration_tokens/new" \
      "{\"uses_allowed\": $uses, \"expiry_time\": $expiry_ts}" | ${pkgs.jq}/bin/jq .
  }
  
  list_tokens() {
    api_call GET "/v1/registration_tokens" | ${pkgs.jq}/bin/jq '.registration_tokens[] | {token: .token, uses_allowed: .uses_allowed, pending: .pending, completed: .completed}'
  }
  
  health_check() {
    echo "=== Service Status ==="
    systemctl status matrix-synapse --no-pager | head -5
    systemctl status nginx --no-pager | head -5
    systemctl status postgresql --no-pager | head -5
    
    if systemctl is-active --quiet authelia; then
      systemctl status authelia --no-pager | head -5
    fi
    
    echo ""
    echo "=== Synapse Health ==="
    ${pkgs.curl}/bin/curl -s "$SYNAPSE_URL/health" && echo " OK" || echo " FAIL"
    
    echo ""
    echo "=== PostgreSQL ==="
    sudo -u postgres ${pkgs.postgresql}/bin/pg_isready && echo "OK" || echo "FAIL"
    
    echo ""
    echo "=== Redis ==="
    ${pkgs.redis}/bin/redis-cli ping
    
    echo ""
    echo "=== Disk Usage ==="
    df -h /var/lib/matrix
  }
  
  backup() {
    local backup_dir="/var/lib/matrix/backups/$(date +%Y%m%d_%H%M%S)"
    mkdir -p "$backup_dir"
    
    info "Creating backup in $backup_dir..."
    
    info "Backing up PostgreSQL..."
    sudo -u postgres ${pkgs.postgresql}/bin/pg_dump synapse | ${pkgs.gzip}/bin/gzip > "$backup_dir/synapse_db.sql.gz"
    
    info "Backing up media..."
    ${pkgs.gnutar}/bin/tar -czf "$backup_dir/media_store.tar.gz" -C /var/lib/matrix/media . 2>/dev/null || true
    
    info "Backing up secrets..."
    cp -r "$SECRETS_DIR" "$backup_dir/"
    
    info "Backup complete!"
    du -sh "$backup_dir"/*
  }
  
  security_status() {
    echo "=== Security Status ==="
    echo ""
    
    if systemctl is-active --quiet falco; then
      echo "Falco: ACTIVE"
    else
      echo "Falco: INACTIVE"
    fi
    
    if systemctl is-active --quiet fail2ban; then
      echo "Fail2ban: ACTIVE"
      ${pkgs.fail2ban}/bin/fail2ban-client status 2>/dev/null | grep "Jail list"
    else
      echo "Fail2ban: INACTIVE"
    fi
    
    echo ""
    echo "Recent Falco Events:"
    if [ -f /var/log/falco/events.log ]; then
      tail -5 /var/log/falco/events.log | ${pkgs.jq}/bin/jq -r '.output // .msg' 2>/dev/null || echo "No events"
    else
      echo "No events logged"
    fi
  }
  
  falco_events() {
    local n=''${1:-20}
    if [ -f /var/log/falco/events.log ]; then
      tail -$n /var/log/falco/events.log | ${pkgs.jq}/bin/jq -r '[.time, .priority, .rule, .output] | @tsv'
    else
      echo "No Falco events found"
    fi
  }
  
  # Command router
  case "$1" in
    create-user)
      create_user "$2" "false"
      ;;
    create-admin)
      create_user "$2" "true"
      ;;
    list-users)
      list_users
      ;;
    user-info)
      api_call GET "/v2/users/@$2:$(hostname -f)" | ${pkgs.jq}/bin/jq .
      ;;
    make-admin)
      api_call PUT "/v2/users/@$2:$(hostname -f)" '{"admin": true}' | ${pkgs.jq}/bin/jq .
      ;;
    reset-password)
      read -s -p "New password: " password
      echo ""
      api_call POST "/v1/reset_password/@$2:$(hostname -f)" "{\"new_password\": \"$password\"}" | ${pkgs.jq}/bin/jq .
      ;;
    create-token)
      create_token "$2" "$3"
      ;;
    list-tokens)
      list_tokens
      ;;
    delete-token)
      api_call DELETE "/v1/registration_tokens/$2" | ${pkgs.jq}/bin/jq .
      ;;
    status)
      systemctl status matrix-synapse nginx postgresql redis-matrix --no-pager
      ;;
    health)
      health_check
      ;;
    logs)
      journalctl -fu "''${2:-matrix-synapse}"
      ;;
    backup)
      backup
      ;;
    server-info)
      api_call GET "/v1/server_version" | ${pkgs.jq}/bin/jq .
      ;;
    security-status)
      security_status
      ;;
    falco-events)
      falco_events "$2"
      ;;
    help|--help|-h|"")
      show_help
      ;;
    *)
      error "Unknown command: $1"
      ;;
  esac
''
