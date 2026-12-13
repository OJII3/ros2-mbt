#!/usr/bin/env bash
# MoonBit Fibonacci action server (examples/action_server) against an
# rclpy action client, for both supported Fibonacci interface packages.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
client_script="$repo_root/scripts/ros2_fibonacci_action_client.py"
tmp_dir=$(mktemp -d)
server_pid=""
server_grouped=0

terminate_process_tree() {
  local parent_pid="$1"
  local child_pid
  while IFS= read -r child_pid; do
    terminate_process_tree "$child_pid"
  done < <(pgrep -P "$parent_pid" 2>/dev/null || true)
  kill -TERM "$parent_pid" 2>/dev/null || true
}

cleanup() {
  trap - EXIT INT TERM
  if [[ -n "$server_pid" ]]; then
    if [[ "$server_grouped" -eq 1 ]]; then
      kill -TERM -- "-$server_pid" 2>/dev/null || true
    else
      kill -TERM "$server_pid" 2>/dev/null || true
    fi
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf -- "$tmp_dir"
}
trap cleanup EXIT INT TERM

if ! command -v python3 >/dev/null 2>&1 || \
  ! python3 -c 'import rclpy; from action_tutorials_interfaces.action import Fibonacci as TutorialFibonacci; from example_interfaces.action import Fibonacci as ExampleFibonacci' \
    >/dev/null 2>&1; then
  echo "Python ROS 2 Jazzy environment unavailable; enter nix develop .#ros2 or source a ROS 2 setup first" >&2
  exit 127
fi

if command -v moon >/dev/null 2>&1; then
  moon_build_command=(moon build --release --target native)
else
  moon_build_command=(nix develop --command moon build --release --target native)
fi

# Build before starting so compilation time is not counted against
# discovery and completion timeouts.
"${moon_build_command[@]}" >"$tmp_dir/moon-build.log" 2>&1
server_executable="$repo_root/_build/native/release/build/examples/action_server/action_server.exe"
if [[ ! -x "$server_executable" ]]; then
  echo "action server executable not found at $server_executable" >&2
  cat "$tmp_dir/moon-build.log" >&2
  exit 1
fi

start_server() {
  local package="$1"
  server_log="$tmp_dir/fibonacci-action-server-$package.log"
  if command -v setsid >/dev/null 2>&1; then
    setsid env ROS2_MBT_ACTION_PACKAGE="$package" "$server_executable" >"$server_log" 2>&1 &
    server_grouped=1
  else
    env ROS2_MBT_ACTION_PACKAGE="$package" "$server_executable" >"$server_log" 2>&1 &
    server_grouped=0
  fi
  server_pid=$!

  local ready=0
  for _ in {1..100}; do
    if grep -Fq FIBONACCI_ACTION_SERVER_READY "$server_log"; then
      ready=1
      break
    fi
    if ! kill -0 "$server_pid" 2>/dev/null; then
      break
    fi
    sleep 0.1
  done
  if [[ "$ready" -ne 1 ]]; then
    echo "MoonBit Fibonacci action server ($package) did not become ready:" >&2
    cat "$server_log" >&2
    exit 1
  fi
}

stop_server() {
  if [[ -n "$server_pid" ]]; then
    if [[ "$server_grouped" -eq 1 ]]; then
      kill -TERM -- "-$server_pid" 2>/dev/null || true
    else
      kill -TERM "$server_pid" 2>/dev/null || true
    fi
    wait "$server_pid" 2>/dev/null || true
    server_pid=""
    server_grouped=0
  fi
}

for package in example_interfaces action_tutorials_interfaces; do
  start_server "$package"
  client_log="$tmp_dir/rclpy-action-client-$package.log"
  set +e
  ROS2_MBT_ACTION_PACKAGE="$package" \
    timeout 60 python3 -u "$client_script" >"$client_log" 2>&1
  client_status=$?
  set -e
  stop_server
  if [[ "$client_status" -ne 0 ]]; then
    echo "rclpy Fibonacci client ($package) failed with exit $client_status:" >&2
    cat "$client_log" >&2
    echo "--- MoonBit action server log ---" >&2
    cat "$server_log" >&2
    exit 1
  fi
  grep -Fq "STATUS 4" "$client_log"
  grep -Fq "RESULT [0, 1, 1, 2, 3, 5]" "$client_log"
  echo "MoonBit action server interop passed for $package"
done
