#!/bin/bash
# Source this from the repo scripts. Do not change the system developer directory.
export SDKROOT="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
test -d "$SDKROOT"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
