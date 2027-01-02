name = "OJII3/ros2-mbt"

version = "0.18.1"

readme = "README.md"

repository = "https://github.com/OJII3/ros2-mbt"

license = "MIT"

keywords = [ "dds", "rtps", "ros2" ]

preferred_target = "native"

description = "A small DDS/RTPS compatibility layer for MoonBit and ROS 2"

options(
  warnings: "+all@all-missing_doc",
)

import {
  "OJII3/moq-mbt@0.15.0",
}
