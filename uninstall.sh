#!/usr/bin/env bash
# Remove what install.sh added. The clone itself is left in place.
exec "$(dirname "$0")/install.sh" --uninstall "$@"
