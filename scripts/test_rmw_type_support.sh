#!/usr/bin/env bash
set -euo pipefail

script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
repo_root=$(cd "$(dirname "$script_path")/.." && pwd)
out_dir=${1:-"$repo_root/build"}

# The default development shell does not carry the ROS 2 environment, so
# re-enter the flake's ROS 2 shell when it is not already sourced.
if [[ -z "${AMENT_PREFIX_PATH:-}" ]]; then
  if [[ "${RMW_SHIM_REEXEC:-0}" != "1" ]] &&
    command -v nix >/dev/null 2>&1 &&
    [[ -f "$repo_root/flake.nix" ]]; then
    exec env RMW_SHIM_REEXEC=1 nix develop "$repo_root#ros2" --command bash "$script_path" "$@"
  fi
  echo "AMENT_PREFIX_PATH is not set; enter a ROS 2 Jazzy environment first" >&2
  exit 1
fi

ros_prefixes=()
IFS=':' read -r -a ament_prefixes <<<"${AMENT_PREFIX_PATH}"
for prefix in "${ament_prefixes[@]}"; do
  [[ -n "$prefix" && -d "$prefix/include" ]] || continue
  ros_prefixes+=("$prefix")
done
if [[ ${#ros_prefixes[@]} -eq 0 ]]; then
  echo "no include directories found in AMENT_PREFIX_PATH" >&2
  exit 1
fi

include_flags=()
lib_flags=()
rpath_flags=()
for prefix in "${ros_prefixes[@]}"; do
  include_flags+=("-I$prefix/include")
  for package_include in "$prefix"/include/*/; do
    [[ -d "$package_include" ]] || continue
    include_flags+=("-I${package_include%/}")
  done
  if [[ -d "$prefix/lib" ]]; then
    lib_flags+=("-L$prefix/lib")
    rpath_flags+=("-Wl,-rpath,$prefix/lib")
  fi
done

mkdir -p "$out_dir"
test_binary="$out_dir/test_rmw_type_support"
c++ -std=c++17 -O2 -Wall -Wextra -Wno-unused-parameter \
  "${include_flags[@]}" \
  -I"$repo_root/rmw/ffi/shim" \
  "$repo_root/rmw/ffi/shim/type_support.cpp" \
  "$repo_root/rmw/ffi/shim/tests/test_type_support.cpp" \
  "${lib_flags[@]}" "${rpath_flags[@]}" \
  -lfastcdr -lrosidl_runtime_c -lrcutils \
  -lrosidl_typesupport_fastrtps_c -lrosidl_typesupport_fastrtps_cpp \
  -lstd_msgs__rosidl_typesupport_c -lstd_msgs__rosidl_typesupport_cpp \
  -lstd_msgs__rosidl_generator_c \
  -lexample_interfaces__rosidl_typesupport_c -lexample_interfaces__rosidl_typesupport_cpp \
  -lexample_interfaces__rosidl_generator_c \
  -o "$test_binary"

"$test_binary"
