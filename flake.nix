{
  description = "Matrix Synapse Full Stack - NixOS Configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-24.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    
    # For additional formatters and tools
    flake-utils.url = "github:numtide/flake-utils";
    
    # Secure boot and image building
    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, flake-utils, nixos-generators, ... }@inputs:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      
      # Overlay for unstable packages we need
      unstableOverlay = final: prev: {
        unstable = import nixpkgs-unstable {
          system = prev.system;
          config.allowUnfree = true;
        };
      };

      # Matrix stack module
      matrixModule = import ./modules/matrix-stack.nix;
      
      # Default configuration
      defaultConfig = {
        matrix = {
          domain = "matrix.example.com";
          enableAuthelia = true;
          enableCoturn = true;
          enableMonitoring = false;
          enableFalco = true;
          
          # Security
          security = {
            enableGvisor = true;
            enableHardening = true;
          };
        };
      };
      
    in {
      # NixOS modules that can be imported
      nixosModules = {
        matrix-stack = matrixModule;
        default = matrixModule;
      };

      # NixOS configurations for different deployment scenarios
      nixosConfigurations = {
        # Full Matrix server configuration
        matrix-server = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            ({ config, pkgs, ... }: {
              nixpkgs.overlays = [ unstableOverlay ];
            })
            matrixModule
            ./configurations/server.nix
          ];
          specialArgs = { inherit inputs; };
        };

        # Minimal configuration for testing
        matrix-minimal = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            ({ config, pkgs, ... }: {
              nixpkgs.overlays = [ unstableOverlay ];
            })
            matrixModule
            ./configurations/minimal.nix
          ];
          specialArgs = { inherit inputs; };
        };

        # Container/VM configuration
        matrix-container = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            ({ config, pkgs, ... }: {
              nixpkgs.overlays = [ unstableOverlay ];
            })
            matrixModule
            ./configurations/container.nix
          ];
          specialArgs = { inherit inputs; };
        };
      };

      # Image builders
      packages = forAllSystems (system:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ unstableOverlay ];
            config.allowUnfree = true;
          };
        in {
          # Build different image formats
          
          # Raw disk image
          raw-image = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/server.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "raw";
            specialArgs = { inherit inputs; };
          };

          # QCOW2 for QEMU/KVM
          qcow2-image = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/server.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "qcow";
            specialArgs = { inherit inputs; };
          };

          # ISO installer
          iso = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/installer.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "iso";
            specialArgs = { inherit inputs; };
          };

          # Amazon AMI
          ami = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/server.nix
              ./configurations/cloud/aws.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "amazon";
            specialArgs = { inherit inputs; };
          };

          # Google Cloud image
          gce = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/server.nix
              ./configurations/cloud/gcp.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "gce";
            specialArgs = { inherit inputs; };
          };

          # Azure VHD
          azure = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/server.nix
              ./configurations/cloud/azure.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "azure";
            specialArgs = { inherit inputs; };
          };

          # Docker/OCI container image
          docker = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/container.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "docker";
            specialArgs = { inherit inputs; };
          };

          # Proxmox LXC
          proxmox-lxc = nixos-generators.nixosGenerate {
            inherit system;
            modules = [
              matrixModule
              ./configurations/container.nix
              ({ config, ... }: {
                nixpkgs.overlays = [ unstableOverlay ];
              })
            ];
            format = "proxmox-lxc";
            specialArgs = { inherit inputs; };
          };

          # Admin tools package
          matrix-admin-tools = pkgs.callPackage ./packages/admin-tools.nix { };
          
          default = self.packages.${system}.qcow2-image;
        }
      );

      # Development shell
      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in {
          default = pkgs.mkShell {
            buildInputs = with pkgs; [
              nixos-rebuild
              nixos-generators
              qemu
              cloud-utils
              jq
              yq
            ];
            
            shellHook = ''
              echo "Matrix NixOS Development Shell"
              echo ""
              echo "Build commands:"
              echo "  nix build .#qcow2-image  - Build QCOW2 image"
              echo "  nix build .#iso          - Build ISO installer"
              echo "  nix build .#docker       - Build Docker image"
              echo "  nix build .#ami          - Build AWS AMI"
              echo ""
              echo "Test in VM:"
              echo "  nixos-rebuild build-vm --flake .#matrix-server"
              echo ""
            '';
          };
        }
      );

      # Checks
      checks = forAllSystems (system: {
        # Validate the configuration builds
        build = self.nixosConfigurations.matrix-server.config.system.build.toplevel;
      });
    };
}
