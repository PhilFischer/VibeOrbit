#!/bin/bash

set -e

# Allow git to operate on the host-mounted workspace regardless of uid mismatch
git config --global --add safe.directory /workspace

cd /workspace

# Keep container alive so `orbit_attach` can exec into it
exec sleep infinity