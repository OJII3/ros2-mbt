# Show available tasks.
default:
    @just --list

# Format source files.
fmt:
    moon fmt

# Check formatting, types, native tests, and proofs.
verify: fmt-check check test prove

fmt-check:
    moon fmt --check

check:
    moon check

# Debug native linking needs the pinned toolchain:
# https://github.com/moonbitlang/moonbit-docs/issues/1322

# Run native tests in debug mode (fast to compile).
test:
    moon test --target native

# Run native tests with optimization enabled (much slower to build).
test-release:
    moon test --target native --release

# Run native release benchmarks.
bench:
    moon bench --target native --release

# Run the FastCDR typesupport glue unit tests in the ROS 2 shell.
test-typesupport:
    nix develop .#ros2 --command bash scripts/test_rmw_type_support.sh

# Run the RMW C ABI tests (waits, events, QoS, lifecycle) in the ROS 2 shell.
test-rmw-c-api:
    nix develop .#ros2 --command bash scripts/test_rmw_c_api.sh

# Build and install the rmw implementation as an ament package.
build-rmw prefix="build/rmw-ament":
    nix develop .#ros2 --command bash scripts/build_rmw_ament.sh "{{prefix}}"

# Check that the rmw implementation loads through RMW_IMPLEMENTATION.
interop-rmw:
    nix develop .#ros2 --command bash scripts/ros2_rmw_interop.sh

# Prove contracts and loop invariants in proof-enabled packages.
prove:
    moon prove

# Run ROS 2 Jazzy interoperability checks.
interop-cli:
    nix develop .#ros2 --command bash scripts/ros2_cli_interop.sh

interop-action:
    nix develop .#ros2 --command bash scripts/ros2_action_interop.sh

interop-parameter:
    nix develop .#ros2 --command bash scripts/ros2_parameter_interop.sh

# Run ROS 2 interoperability tests in Podman.
interop-podman stage="all":
    bash scripts/ros2_podman_interop.sh "{{stage}}"
