{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  # Container/VM optimized Matrix configuration
  
  services.matrix-stack = {
    enable = true;
    domain = "matrix.example.com";
    
    enableAuthelia = true;
    enableCoturn = true;
    enableMonitoring = false;  # Disable for smaller footprint
    enableCloudflared = false;
    
    enableRegistration = false;
    registrationRequiresToken = true;
    enableFederation = true;
    
    security = {
      enableFalco = true;
      enableHardening = true;
    };
    
    # Smaller resource limits for containers
    resources.synapse = {
      maxUploadSize = "50M";
      cacheMemory = "256M";
    };
    
    redis.maxMemory = "128mb";
  };

  # Container-optimized boot
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/sda";
  boot.initrd.availableKernelModules = [ "virtio_pci" "virtio_blk" "virtio_net" ];

  # Smaller system footprint
  documentation.enable = false;
  documentation.man.enable = false;
  documentation.nixos.enable = false;

  # Networking
  networking = {
    hostName = "matrix-container";
    firewall.enable = true;
    useDHCP = true;
  };

  # Single root filesystem
  fileSystems."/" = {
    device = "/dev/sda1";
    fsType = "ext4";
  };

  # Minimal packages
  environment.systemPackages = with pkgs; [
    vim
    curl
    jq
  ];

  # SSH for access
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "yes";
  };

  # Initial root password (change after first boot!)
  users.users.root.initialPassword = "changeme";

  # Cloud-init for dynamic configuration
  services.cloud-init.enable = true;

  # Automatic resizing
  boot.growPartition = true;

  system.stateVersion = "24.05";
}
