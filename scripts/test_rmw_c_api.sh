#!/usr/bin/env bash
# C ABI tests for rmw_fastrtps_standalone_mbt.
#
# Builds the shared library with scripts/build_rmw_lib.sh and runs
# rmw/ffi/shim/tests/test_rmw_c_api.cpp, which covers rmw_wait timeouts,
# guard-condition wakeups, non-ready NULL-ing, matched events, QoS
# normalization, QoS compatibility, and entity lifecycle churn.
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

bash "$repo_root/scripts/build_rmw_lib.sh" "$out_dir"

include_flags=()
lib_flags=()
rpath_flags=()
IFS=':' read -r -a ament_prefixes <<<"${AMENT_PREFIX_PATH}"
for prefix in "${ament_prefixes[@]}"; do
  [[ -n "$prefix" && -d "$prefix/include" ]] || continue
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
lib_flags+=("-L$out_dir/lib")
rpath_flags+=("-Wl,-rpath,$out_dir/lib")

test_binary="$out_dir/test_rmw_c_api"
c++ -std=c++17 -O2 -Wall -Wextra -Wno-unused-parameter \
  "${include_flags[@]}" \
  "$repo_root/rmw/ffi/shim/tests/test_rmw_c_api.cpp" \
  "${lib_flags[@]}" "${rpath_flags[@]}" \
  -lrmw_fastrtps_standalone_mbt -lrmw -lrcutils -lrosidl_runtime_c \
  -lrosidl_typesupport_cpp -lstd_msgs__rosidl_typesupport_cpp \
  -lstd_msgs__rosidl_generator_c \
  -lpthread -ldl \
  -o "$test_binary"

export ROS_DOMAIN_ID=${ROS2_MBT_C_API_TEST_DOMAIN_ID:-213}
export ROS2_MBT_IP=${ROS2_MBT_IP:-127.0.0.1}
export ROS2_MBT_MULTICAST_IP=${ROS2_MBT_MULTICAST_IP:-127.0.0.1}

timeout --kill-after=5s 120s "$test_binary"
