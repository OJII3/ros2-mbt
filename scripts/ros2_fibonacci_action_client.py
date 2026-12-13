#!/usr/bin/env python3
"""A deterministic ROS 2 Fibonacci action client for MoonBit interop tests.

Pairs with the MoonBit action server example; run through
scripts/ros2_action_server_interop.sh. Exits non-zero unless the goal is
accepted, feedback is published, and the result is the expected sequence.
"""

import os
import sys

import rclpy
from rclpy.action import ActionClient
from rclpy.node import Node

ACTION_PACKAGE = os.environ.get("ROS2_MBT_ACTION_PACKAGE", "example_interfaces")
if ACTION_PACKAGE == "example_interfaces":
    from example_interfaces.action import Fibonacci
elif ACTION_PACKAGE == "action_tutorials_interfaces":
    from action_tutorials_interfaces.action import Fibonacci
else:
    raise RuntimeError(f"Unsupported action package: {ACTION_PACKAGE}")

EXPECTED_SEQUENCE = [0, 1, 1, 2, 3, 5]
GOAL_STATUS_SUCCEEDED = 4


class FibonacciClient(Node):
    def __init__(self) -> None:
        super().__init__("rclpy_fibonacci_client")
        self._client = ActionClient(self, Fibonacci, "/fibonacci")
        self.feedback_sequences = []

    def wait_for_server(self) -> bool:
        return self._client.wait_for_server(timeout_sec=30)

    def feedback_callback(self, message) -> None:
        feedback = message.feedback
        if hasattr(feedback, "partial_sequence"):
            sequence = list(feedback.partial_sequence)
        else:
            sequence = list(feedback.sequence)
        self.feedback_sequences.append(sequence)
        print(f"FEEDBACK {sequence}", flush=True)

    def run_goal(self) -> bool:
        goal = Fibonacci.Goal()
        goal.order = 6
        send_future = self._client.send_goal_async(
            goal, feedback_callback=self.feedback_callback
        )
        rclpy.spin_until_future_complete(self, send_future, timeout_sec=30)
        if not send_future.done() or send_future.result() is None:
            print("SendGoal did not complete", flush=True)
            return False
        handle = send_future.result()
        print(f"ACCEPTED {handle.accepted}", flush=True)
        if not handle.accepted:
            return False

        result_future = handle.get_result_async()
        rclpy.spin_until_future_complete(self, result_future, timeout_sec=30)
        if not result_future.done() or result_future.result() is None:
            print("GetResult did not complete", flush=True)
            return False
        wrapped = result_future.result()
        sequence = list(wrapped.result.sequence)
        print(f"STATUS {wrapped.status}", flush=True)
        print(f"RESULT {sequence}", flush=True)
        return (
            wrapped.status == GOAL_STATUS_SUCCEEDED
            and sequence == EXPECTED_SEQUENCE
            and [0, 1, 1] in self.feedback_sequences
        )


def main() -> int:
    rclpy.init()
    node = FibonacciClient()
    try:
        if not node.wait_for_server():
            print("Fibonacci action server not available", flush=True)
            return 1
        return 0 if node.run_goal() else 1
    finally:
        node.destroy_node()
        rclpy.shutdown()


if __name__ == "__main__":
    sys.exit(main())
