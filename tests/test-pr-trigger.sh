#!/usr/bin/env bash
# check-pr-trigger.awk: only triggers that run for the whole PR lifecycle count.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

check() { assert_eq "$1" "$(printf '%b' "$2" | awk -f "$ROOT/check-pr-trigger.awk")"; }

check true  'on: pull_request\n'
check true  'on: pull_request_target\n'
check true  'on: [push, pull_request]\n'
check false 'on: [push]\n'
check false 'on: push\n'
check false 'on:\n  push:\n    branches: [master]\n'
check true  'on:\n  pull_request:\n'
check true  'on:\n  pull_request:\n    branches: [master]\njobs:\n  a:\n'
check false 'on:\n  pull_request:\n    paths:\n      - "src/**"\n'
check false 'on:\n  pull_request:\n    paths-ignore: ["docs/**"]\njobs:\n'
check true  'on:\n  pull_request:\n    types: [opened, reopened, synchronize]\n'
check true  'on:\n  pull_request:\n    types:\n      - opened\n      - reopened\n      - synchronize\n'
check false 'on:\n  pull_request:\n    types: [opened, synchronize]\n'
check false 'on:\n  pull_request:\n    types:\n      - closed\njobs:\n'
check true  'on:\n  pull_request:\n    paths: [a]\n  pull_request_target:\n'
check true  'on:\n  pull_request_target:\n  pull_request:\n    paths: [a]\n'
check false 'on:\n  push:\njobs:\n  pull_request:\n'
check false '# on: pull_request\non: push\n'
