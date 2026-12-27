#!/usr/bin/env bash
# Load check for the experimental rmw_fastrtps_standalone_mbt implementation.
# It builds the ament package, installs it into a temporary prefix, and checks
# that ROS 2 picks it up through RMW_IMPLEMENTATION. Middleware behaviour is
# still stubbed, so this only covers loading and registration.
set -eo pipefail

script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
repo_root=$(cd "$(dirname "$script_path")/.." && pwd)
implementation=rmw_fastrtps_standalone_mbt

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

tmp_prefix=$(mktemp -d)
trap 'rm -rf -- "$tmp_prefix"' EXIT

bash "$repo_root/scripts/build_rmw_ament.sh" "$tmp_prefix"

install_dir="$tmp_prefix/install"
library="$install_dir/lib/lib$implementation.so"

for resource in packages rmw_typesupport rmw_typesupport_c rmw_typesupport_cpp; do
  marker="$install_dir/share/ament_index/resource_index/$resource/$implementation"
  if [[ ! -f "$marker" ]]; then
    echo "missing ament index resource: $marker" >&2
    exit 1
  fi
done

expected_symbols=$(LC_ALL=C sort "$repo_root/rmw/ffi/shim/rmw_symbols.txt")
exported_symbols=$(
  nm -D --defined-only "$library" |
    awk '{print $NF}' |
    grep '^rmw_' |
    LC_ALL=C sort
)
if [[ "$exported_symbols" != "$expected_symbols" ]]; then
  echo "exported rmw_* symbols do not match rmw/ffi/shim/rmw_symbols.txt" >&2
  diff -u <(printf '%s\n' "$expected_symbols") <(printf '%s\n' "$exported_symbols") >&2 || true
  exit 1
fi
echo "Exported rmw_* symbols: $(printf '%s\n' "$exported_symbols" | wc -l)"

source "$install_dir/share/$implementation/local_setup.bash"

if ! ros2 pkg list 2>/dev/null | grep -qx "$implementation"; then
  echo "ros2 pkg list does not contain $implementation" >&2
  exit 1
fi

report=$(RMW_IMPLEMENTATION="$implementation" ros2 doctor --report 2>&1 || true)
if ! grep -qE "middleware name[[:space:]]*:[[:space:]]*$implementation" <<<"$report"; then
  echo "ros2 doctor --report did not report middleware name $implementation" >&2
  printf '%s\n' "$report" >&2
  exit 1
fi
grep -E "middleware name[[:space:]]*:" <<<"$report"

echo "Loaded $implementation from $install_dir"
