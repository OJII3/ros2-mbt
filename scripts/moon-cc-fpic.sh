#!/bin/sh
set -eu

# MoonBit compiles its bundled C runtime without -fPIC, so the objects cannot
# be linked into a shared library. The rmw shim links the c_api_impl archive with
# --whole-archive, so every object must be position independent. moon invokes
# MOON_CC_WRAPPER with the compiler executable as the first argument.
#
# This is POSIX sh because the Nix build sandbox provides /bin/sh but not
# /usr/bin/env.
if [ "$#" -eq 0 ]; then
  echo "usage: $0 <compiler> [arguments...]" >&2
  exit 1
fi

compiler=$1
shift
exec "$compiler" -fPIC "$@"
