#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Load only pure discovery helpers; do not invoke privileged installer.
source <(sed -n '/^valid_ip(){/p; /^DVRS=()/p; /^add_dvr(){/p; /^parse_scan(){/p' install.sh)
valid_ip 192.168.1.100
! valid_ip 192.168.1.256
! valid_ip 192.168.01.100
add_dvr 192.168.1.100
add_dvr 192.168.1.100
add_dvr 192.168.1.101
[[ ${#DVRS[@]} == 2 ]]
result=$(printf 'Host: 192.168.1.100 ()\tPorts: 80/open/tcp//http///, 554/open/tcp//rtsp///, 443/closed/tcp//https///\tIgnored State: filtered (8)\nHost: 192.168.1.101 ()\tPorts: 37777/open/tcp/////\n' | parse_scan)
[[ $result == $'192.168.1.100 80,554\n192.168.1.101 37777' ]]
echo 'Discovery helper tests: OK'
