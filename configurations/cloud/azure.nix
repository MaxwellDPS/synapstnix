{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/virtualisation/azure-common.nix")
    (modulesPath + "/virtualisation/azure-image.nix")
  ];

  # Azure-specific configuration
  
  virtualisation.azure.agent.enable = true;

  # Azure networking
  networking = {
    hostName = "matrix-azure";
    useDHCP = true;
  };

  # Azure uses Hyper-V
  boot.initrd.availableKernelModules = [ 
    "hv_vmbus" 
    "hv_storvsc" 
    "hv_netvsc" 
    "sd_mod" 
  ];

  # Automatic disk resize
  boot.growPartition = true;
  fileSystems."/".autoResize = true;

  # Azure firewall/NSG handles most rules
  networking.firewall.enable = true;

  # Serial console
  boot.kernelParams = [ "console=ttyS0,115200n8" ];

  # Azure resource disk (temporary storage)
  fileSystems."/mnt/resource" = {
    device = "/dev/sdb1";
    fsType = "ext4";
    options = [ "nofail" "x-systemd.device-timeout=5" ];
  };

  # Azure Monitor agent (optional)
  # services.azure-monitor-agent.enable = true;

  # Use Azure's time sync
  services.chrony.servers = [
    "168.63.129.16"
  ];
}
