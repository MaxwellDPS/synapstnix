{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
  ];

  # ISO installer for Matrix server
  
  # Include Matrix stack for installation
  services.matrix-stack.enable = false;  # Not running during install

  # Installer welcome message
  services.getty.helpLine = ''
    
    ╔════════════════════════════════════════════════════════════════╗
    ║           Matrix Synapse NixOS Installer                       ║
    ╠════════════════════════════════════════════════════════════════╣
    ║                                                                ║
    ║  This installer will help you set up a Matrix Synapse server.  ║
    ║                                                                ║
    ║  Quick Start:                                                  ║
    ║    1. Run: matrix-install                                      ║
    ║    2. Follow the prompts                                       ║
    ║                                                                ║
    ║  Manual Installation:                                          ║
    ║    1. Partition your disk                                      ║
    ║    2. Mount at /mnt                                            ║
    ║    3. Run: nixos-generate-config --root /mnt                   ║
    ║    4. Edit: /mnt/etc/nixos/configuration.nix                   ║
    ║    5. Add Matrix flake to imports                              ║
    ║    6. Run: nixos-install                                       ║
    ║                                                                ║
    ║  Documentation: https://github.com/your/matrix-nixos           ║
    ║                                                                ║
    ╚════════════════════════════════════════════════════════════════╝
    
  '';

  # Installer tools
  environment.systemPackages = with pkgs; [
    vim
    curl
    jq
    git
    parted
    gptfdisk
    
    # Matrix installer script
    (writeShellScriptBin "matrix-install" ''
      #!/usr/bin/env bash
      set -e
      
      echo "╔════════════════════════════════════════════════════════════════╗"
      echo "║           Matrix Synapse NixOS Installer                       ║"
      echo "╚════════════════════════════════════════════════════════════════╝"
      echo ""
      
      # Check if running as root
      if [ "$EUID" -ne 0 ]; then
        echo "Please run as root"
        exit 1
      fi
      
      # Get configuration
      read -p "Enter your Matrix domain (e.g., matrix.example.com): " DOMAIN
      read -p "Enter admin email: " ADMIN_EMAIL
      read -p "Target disk (e.g., /dev/sda): " DISK
      
      echo ""
      echo "Configuration:"
      echo "  Domain: $DOMAIN"
      echo "  Admin Email: $ADMIN_EMAIL"
      echo "  Disk: $DISK"
      echo ""
      read -p "Continue? This will ERASE $DISK! (yes/no): " CONFIRM
      
      if [ "$CONFIRM" != "yes" ]; then
        echo "Aborted"
        exit 1
      fi
      
      echo ""
      echo "Partitioning disk..."
      parted -s "$DISK" -- mklabel gpt
      parted -s "$DISK" -- mkpart ESP fat32 1MiB 512MiB
      parted -s "$DISK" -- set 1 esp on
      parted -s "$DISK" -- mkpart primary 512MiB 100%
      
      echo "Formatting..."
      mkfs.fat -F 32 -n boot "''${DISK}1"
      mkfs.ext4 -L nixos "''${DISK}2"
      
      echo "Mounting..."
      mount "''${DISK}2" /mnt
      mkdir -p /mnt/boot
      mount "''${DISK}1" /mnt/boot
      
      echo "Generating configuration..."
      nixos-generate-config --root /mnt
      
      echo "Creating Matrix configuration..."
      cat > /mnt/etc/nixos/matrix.nix << EOF
      { config, lib, pkgs, ... }:
      
      {
        services.matrix-stack = {
          enable = true;
          domain = "$DOMAIN";
          adminEmail = "$ADMIN_EMAIL";
          
          enableAuthelia = true;
          enableCoturn = true;
          enableMonitoring = true;
          
          security = {
            enableFalco = true;
            enableHardening = true;
          };
        };
        
        networking.hostName = "matrix-server";
        time.timeZone = "UTC";
        
        services.openssh.enable = true;
        
        users.users.admin = {
          isNormalUser = true;
          extraGroups = [ "wheel" ];
        };
        
        nix.settings.experimental-features = [ "nix-command" "flakes" ];
        
        system.stateVersion = "24.05";
      }
      EOF
      
      echo "Updating configuration.nix..."
      sed -i 's|./hardware-configuration.nix|./hardware-configuration.nix\n    ./matrix.nix|' /mnt/etc/nixos/configuration.nix
      
      echo ""
      echo "Configuration created at /mnt/etc/nixos/matrix.nix"
      echo ""
      echo "Next steps:"
      echo "  1. Review/edit /mnt/etc/nixos/configuration.nix"
      echo "  2. Add your SSH key to admin user"
      echo "  3. Run: nixos-install"
      echo "  4. Reboot"
      echo ""
      echo "Post-installation:"
      echo "  1. Create SSO user: authelia-create-user admin $ADMIN_EMAIL"
      echo "  2. Create Matrix admin: matrix-admin create-admin admin"
      echo ""
    '')
  ];

  # Enable networking during install
  networking.useDHCP = true;
  
  # SSH for remote installation
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keys = [
    # Add your SSH key for remote installation
  ];
}
