{
  lib,
  moon2nix,
  moonRegistryIndex,
}:

let
  # The version is owned by moon.mod; packaging files read it from there so
  # releasing only requires editing moon.mod.
  version = lib.head (lib.head (builtins.filter (match: match != null) (
    map (line: builtins.match "version = \"([^\"]+)\"" line)
      (lib.splitString "\n" (builtins.readFile ../moon.mod))
  )));
in
moon2nix.buildMoonPackage {
  name = "ros2-mbt";
  inherit version;

  src = lib.cleanSource ../.;

  moonMod = {
    name = "OJII3/ros2-mbt";
    inherit version;
    preferred-target = "native";
  };
  inherit moonRegistryIndex;
  moonFlags = [ "cmd/ros2-mbt" ];
  doCheck = false;

  meta = {
    description = "A small DDS/RTPS compatibility layer for MoonBit and ROS 2";
    homepage = "https://github.com/OJII3/ros2-mbt";
    license = lib.licenses.mit;
    mainProgram = "ros2-mbt";
    platforms = lib.platforms.unix;
  };
}
