{ config, lib, pkgs, ... }:

{
  # Minimal Matrix configuration for testing
  
  services.matrix-stack = {
    enable = true;
    domain = "localhost";
    
    # Minimal features
    enableAuthelia = false;
    enableCoturn = false;
    enableMonitoring = false;
    enableCloudflared = false;
    
    # Allow local registration for testing
    enableRegistration = true;
    registrationRequiresToken = false;
    
    # Disable federation for testing
    enableFederation = false;
    
    # Minimal security for testing
    security = {
      enableFalco = false;
      enableHardening = false;
    };
  };

  # Basic system config
  boot.loader.systemd-boot.enable = true;
  
  networking = {
    hostName = "matrix-test";
    firewall.enable = true;
  };

  # Test user
  users.users.test = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    initialPassword = "test";
  };

  services.openssh.enable = true;
  
  # Auto-login for testing
  services.getty.autologinUser = "test";

  system.stateVersion = "24.05";
}
