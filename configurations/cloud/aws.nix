{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/virtualisation/amazon-image.nix")
  ];

  # AWS-specific configuration
  
  ec2.hvm = true;

  # Use cloud-init for instance metadata
  services.cloud-init = {
    enable = true;
    network.enable = true;
  };

  # AWS networking
  networking = {
    hostName = "matrix-aws";
    useDHCP = true;
  };

  # Use NVME for storage
  boot.initrd.availableKernelModules = [ "nvme" "xen_blkfront" ];

  # Automatic disk resize
  boot.growPartition = true;
  fileSystems."/".autoResize = true;

  # AWS metadata service
  networking.firewall.allowedTCPPorts = [ ];

  # CloudWatch agent (optional)
  # services.amazon-cloudwatch-agent.enable = true;

  # Use IMDSv2
  ec2.metadata.httpPutResponseHopLimit = 2;

  # Security groups handle firewall, but keep NixOS firewall for defense in depth
  networking.firewall.enable = true;

  # EBS optimizations
  boot.kernel.sysctl = {
    "vm.dirty_ratio" = 80;
    "vm.dirty_background_ratio" = 5;
    "vm.dirty_expire_centisecs" = 12000;
  };
}
