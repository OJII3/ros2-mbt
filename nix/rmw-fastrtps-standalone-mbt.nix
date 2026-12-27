{
  lib,
  buildRosPackage,
  ament-cmake,
  rmw,
  rcutils,
  rosidl-runtime-c,
  rosidl-typesupport-fastrtps-c,
  rosidl-typesupport-fastrtps-cpp,
  fastcdr,
  moon2nix,
  moonRegistryIndex,
}:

let
  # Only the C ABI shim and the MoonBit rmw/ffi package take part in the ROS
  # package build; keep the rest of the checkout out of the source tree.
  src = lib.cleanSourceWith {
    src = ../.;
    filter =
      path: type:
      let
        base = baseNameOf path;
      in
      !(builtins.elem base [
        "_build"
        "build"
        ".mooncakes"
      ]) && lib.cleanSourceFilter path type;
  };

  rmwArchive = moon2nix.buildMoonPackage {
    name = "ros2-mbt-rmw-ffi";
    version = "0.17.0";

    inherit src moonRegistryIndex;
    moonMod = {
      name = "OJII3/ros2-mbt";
      version = "0.17.0";
      preferred-target = "native";
    };
    moonFlags = [ "rmw/ffi" ];
    doCheck = false;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib
      archive=$(find $TMP/_build/native/release/build -name '*.a' -type f | head -n1)
      if [ -z "$archive" ]; then
        echo "moon build did not produce the rmw/ffi archive" >&2
        exit 1
      fi
      install -Dm644 "$archive" $out/lib/libmoonbit_rmw.a
      runHook postInstall
    '';
  };
in
buildRosPackage {
  pname = "ros-jazzy-rmw-fastrtps-standalone-mbt";
  version = "0.17.0";

  inherit src;
  # The ament package lives in ros2/rmw_fastrtps_standalone_mbt and resolves the
  # shim and symbol map relative to the repository root.
  sourceRoot = "source/ros2/rmw_fastrtps_standalone_mbt";

  buildType = "ament_cmake";
  nativeBuildInputs = [ ament-cmake ];
  propagatedBuildInputs = [
    rmw
    rcutils
    rosidl-runtime-c
    rosidl-typesupport-fastrtps-c
    rosidl-typesupport-fastrtps-cpp
    fastcdr
  ];
  cmakeFlags = [ "-DMOONBIT_RMW_ARCHIVE=${rmwArchive}/lib/libmoonbit_rmw.a" ];
  doCheck = false;

  meta = {
    description = "Experimental ROS 2 middleware implementation backed by the MoonBit ros2-mbt library";
    homepage = "https://github.com/OJII3/ros2-mbt";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
