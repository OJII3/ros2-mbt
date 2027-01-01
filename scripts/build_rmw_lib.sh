#!/usr/bin/env bash
set -euo pipefail

script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
repo_root=$(cd "$(dirname "$script_path")/.." && pwd)
out_prefix=${1:-"$repo_root/build"}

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
rmw_found=0
for prefix in "${ros_prefixes[@]}"; do
  include_flags+=("-I$prefix/include")
  for package_include in "$prefix"/include/*/; do
    [[ -d "$package_include" ]] || continue
    include_flags+=("-I${package_include%/}")
  done
  if [[ -d "$prefix/lib" ]]; then
    lib_flags+=("-L$prefix/lib")
  fi
  if [[ -f "$prefix/include/rmw/rmw/rmw.h" ]]; then
    rmw_found=1
  fi
done
if [[ "$rmw_found" -ne 1 ]]; then
  echo "could not find rmw/rmw/rmw.h in AMENT_PREFIX_PATH" >&2
  exit 1
fi

moon_cc_wrapper="$repo_root/scripts/moon-cc-fpic.sh"
if [[ ! -f "$moon_cc_wrapper" ]]; then
  echo "moon C compiler wrapper is missing: $moon_cc_wrapper" >&2
  exit 1
fi
if [[ ! -x "$moon_cc_wrapper" ]]; then
  echo "moon C compiler wrapper is not executable: $moon_cc_wrapper" >&2
  exit 1
fi

(cd "$repo_root" && moon update >/dev/null)
moon_output=$(
  cd "$repo_root" &&
    MOON_CC_WRAPPER="$moon_cc_wrapper" \
      moon build --release --target native --output-json rmw/c_api_impl
)
moon_library=$(
  python3 -c '
import json
import sys

for line in sys.stdin:
    line = line.strip()
    if not line.startswith("{"):
        continue
    try:
        message = json.loads(line)
    except json.JSONDecodeError:
        continue
    if (
        message.get("$message_type") == "artifact"
        and message.get("package") == "OJII3/ros2-mbt/rmw/c_api_impl"
        and message.get("target_backend") == "native"
        and message.get("path", "").endswith(".a")
    ):
        print(message["path"])
        break
' <<<"$moon_output"
)
if [[ -z "$moon_library" ]]; then
  echo "moon build did not report the rmw/c_api_impl foreign library archive" >&2
  printf '%s\n' "$moon_output" >&2
  exit 1
fi

tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT
shim_object="$tmp_dir/rmw_shim.o"
bridge_object="$tmp_dir/rmw_bridge.o"
type_support_object="$tmp_dir/type_support.o"

moon_bin=$(readlink -f "$(command -v moon)")
moon_include=$(cd "$(dirname "$moon_bin")/../include" && pwd)
include_flags+=("-I$moon_include")

cc -fPIC -O2 -std=gnu11 -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter \
  "${include_flags[@]}" \
  -c "$repo_root/rmw/c_api_impl/shim/rmw_shim.c" \
  -o "$shim_object"

cc -fPIC -O2 -std=gnu11 -fvisibility=default -Wall -Wextra -Wno-unused-parameter \
  "${include_flags[@]}" \
  -c "$repo_root/rmw/c_api_impl/shim/rmw_bridge.c" \
  -o "$bridge_object"

c++ -fPIC -O2 -std=c++17 -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter \
  "${include_flags[@]}" \
  -c "$repo_root/rmw/c_api_impl/shim/type_support.cpp" \
  -o "$type_support_object"

mkdir -p "$out_prefix/lib"
library="$out_prefix/lib/librmw_fastrtps_standalone_mbt.so"
c++ -shared -fPIC \
  -Wl,-soname,librmw_fastrtps_standalone_mbt.so \
  -Wl,--version-script="$repo_root/rmw/c_api_impl/shim/rmw.map" \
  -Wl,--whole-archive "$moon_library" -Wl,--no-whole-archive \
  "$shim_object" "$bridge_object" "$type_support_object" \
  "${lib_flags[@]}" -lrmw -lrcutils -lrosidl_runtime_c \
  -lrosidl_typesupport_fastrtps_c -lrosidl_typesupport_fastrtps_cpp \
  -lfastcdr \
  -lpthread -lm -ldl \
  -o "$library"

expected=$(LC_ALL=C sort "$repo_root/rmw/c_api_impl/shim/rmw_symbols.txt")
exported=$(
  nm -D --defined-only "$library" |
    awk '{print $NF}' |
    grep '^rmw_' |
    LC_ALL=C sort
)
if [[ "$exported" != "$expected" ]]; then
  echo "exported rmw_* symbols do not match the expected list" >&2
  diff -u <(printf '%s\n' "$expected") <(printf '%s\n' "$exported") >&2 || true
  exit 1
fi

echo "Exported rmw_* symbols:"
printf '%s\n' "$exported"
echo "Verified $(printf '%s\n' "$exported" | wc -l) rmw_* symbols in $library"
