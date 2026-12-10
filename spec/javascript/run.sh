#!/bin/sh
# The JavaScript tests (Node's own runner, no packages):
#   spec/javascript/run.sh
cd "$(dirname "$0")/../.." && exec node --import ./spec/javascript/register.mjs --test "spec/javascript/*.test.mjs"
