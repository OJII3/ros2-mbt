#!/usr/bin/env bash
# Interoperability checks for the experimental rmw_fastrtps_standalone_mbt
# implementation. Builds the ament package, installs it into a temporary
# prefix, and exercises topics, services, graph queries, transient-local
# durability, events, and actions against itself and rmw_fastrtps_cpp.
set -eo pipefail

script_path=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")
repo_root=$(cd "$(dirname "$script_path")/.." && pwd)
implementation=rmw_fastrtps_standalone_mbt
standard_implementation=rmw_fastrtps_cpp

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

if ! command -v ros2 >/dev/null 2>&1; then
  echo "ROS 2 CLI not found; enter nix develop .#ros2 or source a ROS 2 setup first" >&2
  exit 127
fi

if [[ -z "${ROS2_MBT_IP:-}" && -z "${ROS2_MBT_MULTICAST_IP:-}" ]] &&
  command -v ip >/dev/null 2>&1; then
  host_ip=$(ip -4 route get 239.255.0.1 2>/dev/null | awk '
    {for (i = 1; i <= NF; i++) if ($i == "src") {print $(i + 1); exit}}
  ' || true)
  if [[ -n "$host_ip" ]]; then
    export ROS2_MBT_IP="$host_ip"
    export ROS2_MBT_MULTICAST_IP="$host_ip"
  fi
elif [[ -n "${ROS2_MBT_IP:-}" && -z "${ROS2_MBT_MULTICAST_IP:-}" ]]; then
  export ROS2_MBT_MULTICAST_IP="$ROS2_MBT_IP"
fi

base_ros_domain_id=${ROS_DOMAIN_ID:-42}
scenario_timeout_seconds=${ROS2_MBT_E2E_TIMEOUT_SECONDS:-45}
use_setsid=0
if command -v setsid >/dev/null 2>&1; then
  use_setsid=1
fi

tmp_prefix=$(mktemp -d)
tmp_dir=$(mktemp -d)
bg_pids=()
bg_grouped=()
last_bg_pid=""
last_bg_grouped=0
scenario_directory=""
scenario_count=0

terminate_process() {
  local process_pid="$1"
  local process_grouped="${2:-0}"
  local target="$process_pid"
  if [[ "$process_grouped" -eq 1 ]]; then
    target="-$process_pid"
  fi
  if ! kill -0 -- "$target" 2>/dev/null; then
    return 0
  fi
  kill -TERM -- "$target" 2>/dev/null || true
  sleep 0.1
  kill -KILL -- "$target" 2>/dev/null || true
}

stop_all_bg() {
  local index
  for index in "${!bg_pids[@]}"; do
    terminate_process "${bg_pids[$index]}" "${bg_grouped[$index]:-0}"
  done
  for index in "${!bg_pids[@]}"; do
    wait "${bg_pids[$index]}" 2>/dev/null || true
  done
  bg_pids=()
  bg_grouped=()
}

cleanup() {
  local exit_status=$?
  trap - EXIT INT TERM
  stop_all_bg
  if [[ "$exit_status" -ne 0 ]]; then
    local log_file
    for log_file in "$tmp_dir"/*/*.log "$tmp_dir"/*.log; do
      [[ -f "$log_file" && -s "$log_file" ]] || continue
      printf '\n--- %s ---\n' "$log_file" >&2
      cat "$log_file" >&2
    done
  fi
  rm -rf -- "$tmp_prefix" "$tmp_dir"
  exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

start_bg() {
  local log_file="$1"
  shift
  if [[ "$use_setsid" -eq 1 ]]; then
    setsid timeout --kill-after=2s "${scenario_timeout_seconds}s" "$@" \
      >"$log_file" 2>&1 &
    last_bg_grouped=1
  else
    timeout --kill-after=2s "${scenario_timeout_seconds}s" "$@" \
      >"$log_file" 2>&1 &
    last_bg_grouped=0
  fi
  last_bg_pid=$!
  bg_pids+=("$last_bg_pid")
  bg_grouped+=("$last_bg_grouped")
}

stop_bg() {
  local process_pid="$1"
  [[ -n "$process_pid" ]] || return 0
  local index
  local grouped=0
  for index in "${!bg_pids[@]}"; do
    if [[ "${bg_pids[$index]}" == "$process_pid" ]]; then
      grouped="${bg_grouped[$index]:-0}"
      break
    fi
  done
  terminate_process "$process_pid" "$grouped"
  wait "$process_pid" 2>/dev/null || true
}

wait_for_marker() {
  local log_file="$1"
  local marker="$2"
  local process_pid="${3:-}"
  local deadline=$((SECONDS + ${4:-$scenario_timeout_seconds}))
  while ((SECONDS < deadline)); do
    if [[ -f "$log_file" ]] && grep -Fq -- "$marker" "$log_file"; then
      return 0
    fi
    if [[ -n "$process_pid" ]] && ! kill -0 "$process_pid" 2>/dev/null; then
      if [[ -f "$log_file" ]] && grep -Fq -- "$marker" "$log_file"; then
        return 0
      fi
      echo "process $process_pid exited before emitting marker: $marker" >&2
      return 1
    fi
    sleep 0.05
  done
  echo "timed out waiting for marker: $marker in $log_file" >&2
  return 1
}

assert_log_contains() {
  local log_file="$1"
  local expected="$2"
  local message="$3"
  if ! grep -Fq -- "$expected" "$log_file"; then
    echo "$message" >&2
    return 1
  fi
}

run_timed() {
  timeout --kill-after=2s "${scenario_timeout_seconds}s" "$@"
}

run_scenario() {
  local name="$1"
  shift
  scenario_directory="$tmp_dir/$name"
  mkdir -p "$scenario_directory"
  local domain_id=$(((base_ros_domain_id + scenario_count) % 233))
  scenario_count=$((scenario_count + 1))
  export ROS_DOMAIN_ID="$domain_id"
  printf '\n=== %s (ROS_DOMAIN_ID=%s) ===\n' "$name" "$domain_id"
  "$@"
  stop_all_bg
}

scenario_new_new_talker_listener() {
  local talker_log="$scenario_directory/talker.log"
  start_bg "$talker_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp talker
  local talker_pid=$last_bg_pid
  wait_for_marker "$talker_log" "Publishing:" "$talker_pid"

  local listener_log="$scenario_directory/listener.log"
  start_bg "$listener_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp listener
  local listener_pid=$last_bg_pid
  wait_for_marker "$listener_log" "I heard:" "$listener_pid"
  assert_log_contains "$listener_log" "Hello World" \
    "new-RMW listener did not receive new-RMW talker samples"
  stop_bg "$talker_pid"
  stop_bg "$listener_pid"
}

scenario_standard_talker_new_listener() {
  local talker_log="$scenario_directory/talker.log"
  start_bg "$talker_log" env RMW_IMPLEMENTATION="$standard_implementation" \
    ros2 run demo_nodes_cpp talker
  local talker_pid=$last_bg_pid
  wait_for_marker "$talker_log" "Publishing:" "$talker_pid"

  local listener_log="$scenario_directory/listener.log"
  start_bg "$listener_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp listener
  local listener_pid=$last_bg_pid
  wait_for_marker "$listener_log" "I heard:" "$listener_pid"
  assert_log_contains "$listener_log" "Hello World" \
    "new-RMW listener did not receive rmw_fastrtps_cpp talker samples"
  stop_bg "$talker_pid"
  stop_bg "$listener_pid"
}

scenario_new_talker_standard_listener() {
  local talker_log="$scenario_directory/talker.log"
  start_bg "$talker_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp talker
  local talker_pid=$last_bg_pid
  wait_for_marker "$talker_log" "Publishing:" "$talker_pid"

  local listener_log="$scenario_directory/listener.log"
  start_bg "$listener_log" env RMW_IMPLEMENTATION="$standard_implementation" \
    ros2 run demo_nodes_cpp listener
  local listener_pid=$last_bg_pid
  wait_for_marker "$listener_log" "I heard:" "$listener_pid"
  assert_log_contains "$listener_log" "Hello World" \
    "rmw_fastrtps_cpp listener did not receive new-RMW talker samples"
  stop_bg "$talker_pid"
  stop_bg "$listener_pid"
}

scenario_graph_queries() {
  local talker_log="$scenario_directory/talker.log"
  start_bg "$talker_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp talker
  local talker_pid=$last_bg_pid
  wait_for_marker "$talker_log" "Publishing:" "$talker_pid"

  local node_log="$scenario_directory/node-list.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 node list --no-daemon --spin-time 3 >"$node_log" 2>&1
  assert_log_contains "$node_log" "/talker" \
    "ros2 node list did not discover the new-RMW talker"

  local topic_log="$scenario_directory/topic-list.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 topic list --no-daemon --spin-time 3 >"$topic_log" 2>&1
  assert_log_contains "$topic_log" "/chatter" \
    "ros2 topic list did not discover /chatter"

  local info_log="$scenario_directory/topic-info.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 topic info /chatter --no-daemon --spin-time 3 >"$info_log" 2>&1
  assert_log_contains "$info_log" "Publisher count: 1" \
    "ros2 topic info did not report the talker publisher"
  stop_bg "$talker_pid"
}

scenario_transient_local_late_join() {
  local publisher_log="$scenario_directory/publisher.log"
  start_bg "$publisher_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 topic pub --once --keep-alive 10 -w 0 \
    --qos-durability transient_local /latched std_msgs/msg/String \
    "{data: 'latched from rmw_fastrtps_standalone_mbt'}"
  local publisher_pid=$last_bg_pid
  wait_for_marker "$publisher_log" "publishing #1:" "$publisher_pid"

  sleep 1
  local echo_log="$scenario_directory/echo.log"
  start_bg "$echo_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 topic echo --once --qos-durability transient_local \
    --qos-reliability reliable /latched std_msgs/msg/String
  local echo_pid=$last_bg_pid
  wait_for_marker "$echo_log" "latched from rmw_fastrtps_standalone_mbt" \
    "$echo_pid"
  stop_bg "$publisher_pid"
  stop_bg "$echo_pid"
}

scenario_service_new_new() {
  local server_log="$scenario_directory/server.log"
  start_bg "$server_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp add_two_ints_server
  local server_pid=$last_bg_pid
  sleep 1

  local client_log="$scenario_directory/client.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp add_two_ints_client >"$client_log" 2>&1
  assert_log_contains "$client_log" "Result of add_two_ints: 5" \
    "new-RMW add_two_ints client did not receive the response"
  wait_for_marker "$server_log" "Incoming request" "$server_pid"
  stop_bg "$server_pid"
}

scenario_service_standard_server_new_client() {
  local server_log="$scenario_directory/server.log"
  start_bg "$server_log" env RMW_IMPLEMENTATION="$standard_implementation" \
    ros2 run demo_nodes_cpp add_two_ints_server
  local server_pid=$last_bg_pid
  sleep 1

  local client_log="$scenario_directory/client.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp add_two_ints_client >"$client_log" 2>&1
  assert_log_contains "$client_log" "Result of add_two_ints: 5" \
    "new-RMW client did not receive a response from the standard server"
  stop_bg "$server_pid"
}

scenario_service_new_server_standard_client() {
  local server_log="$scenario_directory/server.log"
  start_bg "$server_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp add_two_ints_server
  local server_pid=$last_bg_pid
  sleep 1

  local client_log="$scenario_directory/client.log"
  run_timed env RMW_IMPLEMENTATION="$standard_implementation" \
    ros2 run demo_nodes_cpp add_two_ints_client >"$client_log" 2>&1
  assert_log_contains "$client_log" "Result of add_two_ints: 5" \
    "standard client did not receive a response from the new server"
  wait_for_marker "$server_log" "Incoming request" "$server_pid"
  stop_bg "$server_pid"
}

scenario_service_cli() {
  local server_log="$scenario_directory/server.log"
  start_bg "$server_log" env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp add_two_ints_server
  local server_pid=$last_bg_pid
  sleep 1

  local list_log="$scenario_directory/service-list.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 service list --no-daemon --spin-time 3 >"$list_log" 2>&1
  assert_log_contains "$list_log" "/add_two_ints" \
    "ros2 service list did not discover /add_two_ints"
  assert_log_contains "$list_log" "/add_two_ints_server/get_parameters" \
    "ros2 service list did not discover the node parameter services"

  local call_log="$scenario_directory/service-call.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 service call /add_two_ints example_interfaces/srv/AddTwoInts \
    "{a: 7, b: 8}" >"$call_log" 2>&1
  assert_log_contains "$call_log" "sum=15" \
    "ros2 service call did not return the expected response"
  stop_bg "$server_pid"
}

scenario_matched_events() {
  local log="$scenario_directory/matched-event-detect.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ros2 run demo_nodes_cpp matched_event_detect >"$log" 2>&1
  assert_log_contains "$log" "First subscription is connected." \
    "matched event was not delivered for a new subscription"
  assert_log_contains "$log" "Last publisher is disconnected." \
    "matched event was not delivered when a publisher disconnected"
}

scenario_action_new_new() {
  local server_log="$scenario_directory/action-server.log"
  start_bg "$server_log" env RMW_IMPLEMENTATION="$implementation" \
    ROS2_MBT_ACTION_PACKAGE=example_interfaces \
    python3 -u "$repo_root/scripts/ros2_fibonacci_action_server.py"
  local server_pid=$last_bg_pid
  wait_for_marker "$server_log" "FIBONACCI_ACTION_SERVER_READY" "$server_pid"

  local client_log="$scenario_directory/action-client.log"
  run_timed env RMW_IMPLEMENTATION="$implementation" \
    ROS2_MBT_ACTION_PACKAGE=example_interfaces \
    python3 -u "$repo_root/scripts/ros2_fibonacci_action_client.py" \
    >"$client_log" 2>&1
  assert_log_contains "$client_log" "STATUS 4" \
    "new-RMW Fibonacci action client did not reach the succeeded goal status"
  assert_log_contains "$client_log" "RESULT [0, 1, 1, 2, 3, 5]" \
    "new-RMW Fibonacci action client received an unexpected result"
  stop_bg "$server_pid"
}

# 1. Package resources, exported symbols, and middleware identification.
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

# 2-9. Behavioural scenarios, each on its own ROS domain.
run_scenario new-new-topic scenario_new_new_talker_listener
run_scenario standard-talker-new-listener scenario_standard_talker_new_listener
run_scenario new-talker-standard-listener scenario_new_talker_standard_listener
run_scenario graph-queries scenario_graph_queries
run_scenario transient-local-late-join scenario_transient_local_late_join
run_scenario service-new-new scenario_service_new_new
run_scenario service-standard-server-new-client scenario_service_standard_server_new_client
run_scenario service-new-server-standard-client scenario_service_new_server_standard_client
run_scenario service-cli scenario_service_cli
run_scenario matched-events scenario_matched_events
run_scenario action-new-new scenario_action_new_new

echo
echo "All rmw_fastrtps_standalone_mbt interoperability scenarios passed"
