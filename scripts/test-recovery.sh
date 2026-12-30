#!/bin/bash
# Run against a private smoke process. Never signal an installed Peggy instance.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
runner="$(swift build --show-bin-path)/Peggy"
export PEGGY_RECOVERY_TEST="$(uuidgen)"
folder="$(getconf DARWIN_USER_TEMP_DIR)/peggy-test-$PEGGY_RECOVERY_TEST"
[[ ! -e "$folder" ]]
PEGGY_RECOVERY_PHASE=seed "$runner" --smoke-test --recovery-only &
child=$!
for ((i=0; i<300; i++)); do
    if [[ -f "$folder/ready" ]]; then break; fi
    kill -0 "$child"
    sleep 0.1
done
if [[ ! -f "$folder/ready" ]]; then
    echo "No recovery checkpoint; test process will time out." >&2
    exit 1
fi
kill -KILL "$child"
status=0
wait "$child" || status=$?
[[ "$status" == 137 ]]
[[ "$(stat -f %Lp "$folder")" == 700 ]]
echo "PASS forced exit after autosave and private recovery directory"
PEGGY_RECOVERY_PHASE=check "$runner" --smoke-test --recovery-only
[[ ! -e "$folder" ]]
