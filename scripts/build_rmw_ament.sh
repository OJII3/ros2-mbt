#!/usr/bin/env bash
set -euo pipefail

script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
repo_root=$(cd "$(dirname "$script_path")/.." && pwd)
out_prefix=${1:-"$repo_root/build/rmw-ament"}
if [[ $# -gt 0 ]]; then
  shift
fi

# The default development shell does not carry the ROS 2 environment, so
# re-enter the flake's ROS 2 shell when it is not already sourced.
if [[ -z "${AMENT_PREFIX_PATH:-}" ]]; then
  if [[ "${RMW_SHIM_REEXEC:-0}" != "1" ]] &&
    command -v nix >/dev/null 2>&1 &&
    [[ -f "$repo_root/flake.nix" ]]; then
    exec env RMW_SHIM_REEXEC=1 nix develop "$repo_root#ros2" --command bash "$script_path" "$out_prefix" "$@"
  fi
  echo "AMENT_PREFIX_PATH is not set; enter a ROS 2 Jazzy environment first" >&2
  exit 1
fi

build_dir="$out_prefix/build"
install_dir="$out_prefix/install"

cmake -S "$repo_root/ros2/rmw_fastrtps_standalone_mbt" \
  -B "$build_dir" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$install_dir" \
  "$@"
cmake --build "$build_dir" --parallel
cmake --install "$build_dir"

echo
echo "Installed rmw_fastrtps_standalone_mbt into $install_dir"
echo "Load it with:"
echo "  source $install_dir/share/rmw_fastrtps_standalone_mbt/local_setup.bash"
echo "  export RMW_IMPLEMENTATION=rmw_fastrtps_standalone_mbt"
