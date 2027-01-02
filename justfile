default:
    @just --list

fmt:
    moon fmt

verify: fmt-check check test prove

fmt-check:
    moon fmt --check

deps:
    moon update

check: deps
    moon check

# Debug native linking needs the pinned toolchain:
# https://github.com/moonbitlang/moonbit-docs/issues/1322
test: deps
    moon test --target native

test-release: deps
    moon test --target native --release

bench: deps
    moon bench --target native --release

test-typesupport:
    nix develop .#ros2 --command bash scripts/test_rmw_type_support.sh

test-rmw-c-api:
    nix develop .#ros2 --command bash scripts/test_rmw_c_api.sh

build-rmw prefix="build/rmw-ament":
    nix develop .#ros2 --command bash scripts/build_rmw_ament.sh "{{prefix}}"

interop-rmw:
    nix develop .#ros2 --command bash scripts/ros2_rmw_interop.sh

prove: deps
    moon prove

interop-cli:
    nix develop .#ros2 --command bash scripts/ros2_cli_interop.sh

interop-action:
    nix develop .#ros2 --command bash scripts/ros2_action_interop.sh

interop-parameter:
    nix develop .#ros2 --command bash scripts/ros2_parameter_interop.sh

interop-podman stage="all":
    bash scripts/ros2_podman_interop.sh "{{stage}}"
