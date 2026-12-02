#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source <(sed -n '/^ensure_packages(){/,/^}/p; /^require_commands(){/,/^}/p' install.sh)
warn(){ :; }
ask(){ [[ ${ALLOW_INSTALL:-no} == yes ]]; }
dpkg-query(){ [[ ${INSTALLED:-no} == yes ]] && printf 'install ok installed'; }
run(){ return "${INSTALL_RESULT:-0}"; }

INSTALLED=yes
ensure_packages iproute2 curl
require_commands bash
if require_commands bgn_command_that_does_not_exist; then exit 1; fi
INSTALLED=no
if ensure_packages iproute2; then exit 1; fi
ALLOW_INSTALL=yes INSTALL_RESULT=1
if ensure_packages iproute2; then exit 1; fi
INSTALL_RESULT=0
# A successful apt command without an installed package must still fail.
if ensure_packages iproute2; then exit 1; fi
echo 'Dependency checks: OK'
