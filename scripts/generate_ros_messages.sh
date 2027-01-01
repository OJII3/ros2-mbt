#!/usr/bin/env bash
# Regenerate the shipped and fixture MoonBit message modules from the .msg
# sources: production sources live under rosidl/message_sources, and demo
# fixture sources live under rosidl/testdata/message_sources. Run inside the
# development shell:
#   nix develop --command bash scripts/generate_ros_messages.sh
set -euo pipefail

cd "$(dirname "$0")/.."

ROSIDL_WRITE_GENERATED=1 moon test \
  -p OJII3/ros2-mbt/rosidl/testdata/codegen_golden \
  --target native

moon fmt \
  ros/messages/builtin_interfaces \
  ros/messages/std_msgs \
  rosidl/testdata/codegen_fixture
