#!/bin/sh
# Runs Xcode's swift without the compiler settings of a surrounding Nix shell.
exec env -u LD -u CC -u CXX -u DEVELOPER_DIR -u SDKROOT -u MACOSX_DEPLOYMENT_TARGET \
  -u NIX_LDFLAGS -u NIX_CFLAGS_COMPILE /usr/bin/swift "$@"
