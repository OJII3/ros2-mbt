{
  description = "Basic DDS for moonbit and ROS 2";

  inputs = {
    flake-parts.url = "github:hercules-ci/flake-parts";
    moon-registry = {
      url = "git+https://mooncakes.io/git/index";
      flake = false;
    };
    nix-ros-overlay.url = "github:lopsided98/nix-ros-overlay/master";
    nixpkgs.follows = "nix-ros-overlay/nixpkgs";
    moonbit-overlay.url = "github:moonbit-community/moonbit-overlay";
    # moon2nix 026f5a4 replaced `buildMoonPackage` with the moon-nix
    # `buildProject` API, which does not recognize `pkgtype(kind: "executable")`
    # yet. Keep the last revision that supports this package layout.
    moon2nix = {
      url = "github:moonbit-community/moon2nix/2aedf357c4ae945e121c03a4cb56ac86e9edbee2";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.moonbit-overlay.follows = "moonbit-overlay";
    };
  };

  nixConfig = {
    extra-substituters = [
      "https://ros.cachix.org"
      "https://attic.iid.ciirc.cvut.cz/ros"
    ];
    extra-trusted-public-keys = [
      "ros.cachix.org-1:dSyZxI8geDCJrwgvCOHDoAfOm5sV1wCPjBkKL+38Rvo="
      "ros:JR95vUYsShSqfA1VTYoFt1Nz6uXasm5QrcOsGry9f6Q="
    ];
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {

      perSystem =
        { system, ... }:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [ inputs.moonbit-overlay.overlays.default ];
          };
          rosPkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [
              inputs.moonbit-overlay.overlays.default
              inputs.nix-ros-overlay.overlays.default
            ];
          };
          moonbit = pkgs.moonbit-bin.latest;
          # The pinned moon2nix downloads Mooncakes archives from a legacy S3
          # mirror that now returns 404 for current packages. Fetch the same
          # archives from the current Mooncakes download host instead.
          moonPkgs = pkgs.extend (final: prev: {
            fetchurl =
              args:
              prev.fetchurl (
                if
                  args ? url
                  && pkgs.lib.hasPrefix "https://moonbitlang-mooncakes.s3.us-west-2.amazonaws.com/" args.url
                then
                  args
                  // {
                    url =
                      "https://download.mooncakes.io/"
                      + pkgs.lib.removePrefix "https://moonbitlang-mooncakes.s3.us-west-2.amazonaws.com/" args.url;
                  }
                else
                  args
              );
          });
          moon2nix = inputs.moon2nix.lib.mkMoon2Nix {
            pkgs = moonPkgs;
            toolchain = moonbit;
          };
          ros2-mbt = pkgs.callPackage ./nix/ros2-mbt.nix {
            inherit moon2nix;
            moonRegistryIndex = inputs.moon-registry;
          };
          ros2-rmw = rosPkgs.rosPackages.jazzy.callPackage ./nix/rmw-fastrtps-standalone-mbt.nix {
            inherit moon2nix;
            moonRegistryIndex = inputs.moon-registry;
          };
        in
        {
          packages = {
            default = ros2-mbt;
            inherit ros2-mbt;
            inherit ros2-rmw;
          };

          devShells = {
            default = pkgs.mkShell {
              packages = [
                moonbit
                pkgs.just
                pkgs.z3
                pkgs.libmsquic
                pkgs.openssl
              ];
            };
            ros2 = rosPkgs.mkShell {
              packages = [
                moonbit
                pkgs.just
                pkgs.z3
                pkgs.libmsquic
                pkgs.openssl
                rosPkgs.colcon
                rosPkgs.coreutils
                (rosPkgs.rosPackages.jazzy.buildEnv {
                  underlay = true;
                  paths = with rosPkgs.rosPackages.jazzy; [
                    ros-core
                    demo-nodes-cpp
                    example-interfaces
                    action-tutorials-interfaces
                    ament-cmake-core
                  ];
                })
              ];
            };
          };
        };

      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
    };
}
