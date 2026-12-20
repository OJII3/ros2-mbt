#!/usr/bin/env python3
"""Assert MoonBit ROS graph metadata is visible to a ROS 2 participant."""

import os
import sys
import time

import rclpy
from rclpy.executors import ExternalShutdownException
from rclpy.node import Node


EXPECTED_WRITER_VENDOR_PREFIX = bytes([1, 15])


class RosGraphObserver(Node):
    def __init__(self) -> None:
        super().__init__("moonbit_ros_graph_observer")
        self.moon_talker_writer_gids: list[str] = []
        self.matched = False

    def observe(self) -> bool:
        publishers = self.get_publishers_info_by_topic("/chatter")
        self.moon_talker_writer_gids = []
        self.matched = False
        for endpoint in publishers:
            if (
                endpoint.node_namespace != "/demo"
                or endpoint.node_name != "moon_talker"
                or endpoint.topic_type != "std_msgs/msg/String"
            ):
                continue
            gid = bytes(endpoint.endpoint_gid)
            self.moon_talker_writer_gids.append(gid.hex())
            if (
                len(gid) == 16
                and gid[: len(EXPECTED_WRITER_VENDOR_PREFIX)]
                == EXPECTED_WRITER_VENDOR_PREFIX
            ):
                self.matched = True
        return self.matched


def main() -> int:
    rclpy.init()
    node = RosGraphObserver()
    print("ROS_GRAPH_OBSERVER_READY", flush=True)
    deadline = time.monotonic() + float(os.environ.get("ROS2_MBT_GRAPH_TIMEOUT", "40"))
    graph_publishers: list[str] = []
    discovered_nodes: list[tuple[str, str]] = []
    try:
        while rclpy.ok() and time.monotonic() < deadline:
            if node.observe():
                break
            rclpy.spin_once(node, timeout_sec=0.2)
        if rclpy.ok():
            discovered_nodes = node.get_node_names_and_namespaces()
            graph_publishers = [
                f"{endpoint.node_namespace}/{endpoint.node_name}:{endpoint.topic_type}:"
                f"{bytes(endpoint.endpoint_gid).hex()}"
                for endpoint in node.get_publishers_info_by_topic("/chatter")
            ]
    except ExternalShutdownException:
        pass
    finally:
        node.destroy_node()
        if rclpy.ok():
            rclpy.shutdown()
    if not node.matched:
        print(
            "ROS 2 graph observer timed out: "
            f"discovered_chatter_publishers={graph_publishers}, "
            f"moon_talker_writer_gids={node.moon_talker_writer_gids}, "
            f"discovered_nodes={discovered_nodes}",
            file=sys.stderr,
        )
        return 1
    print("ROS_DISCOVERY_INFO_MATCHED /demo/moon_talker /chatter", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
