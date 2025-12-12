{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/virtualisation/google-compute-image.nix")
  ];

  # GCP-specific configuration
  
  virtualisation.googleCompute = {
    # Enable GCP guest agent
    enable = true;
  };

  # GCP networking
  networking = {
    hostName = "matrix-gcp";
    useDHCP = true;
  };

  # GCP uses virtio
  boot.initrd.availableKernelModules = [ "virtio_pci" "virtio_blk" "virtio_net" "virtio_scsi" ];

  # Automatic disk resize
  boot.growPartition = true;
  fileSystems."/".autoResize = true;

  # GCP Ops Agent (optional monitoring)
  # Can be enabled for Cloud Monitoring integration

  # GCP firewall handles most rules
  networking.firewall.enable = true;

  # Serial console for debugging
  boot.kernelParams = [ "console=ttyS0,38400n8" ];

  # GCP disk optimizations
  boot.kernel.sysctl = {
    "vm.dirty_ratio" = 80;
    "vm.dirty_background_ratio" = 5;
  };

  # Use Google's NTP servers
  services.chrony.servers = [
    "metadata.google.internal"
  ];
}
