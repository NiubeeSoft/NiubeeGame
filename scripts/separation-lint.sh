#!/bin/sh
# Separation lint - local mirror of the CI "engine/demo separation lint" job.
# Run this BEFORE every commit: the CI job greps these exact patterns and the
# R125 lesson (commit 6a1ce42) was that comment-only references in runtime/
# files trip the plain grep just like real dependencies do.
#
# Rules (mirrored verbatim from the CI workflow):
#   1. runtime/ must never reference the host layer (niubee.host).
#   2. runtime/ must never reference experiments/ (path strings count - even
#      in comments; name generators by package instead of full path).
#   3. An experiment package must never depend on another experiment.
set -e
cd "$(dirname "$0")/.."

if grep -rn "niubee\.host" runtime/ ; then
    echo "SEPARATION FAIL: runtime references the host layer" >&2
    exit 1
fi
if grep -rn "experiments/" runtime/ ; then
    echo "SEPARATION FAIL: runtime references experiments" >&2
    exit 1
fi
if grep -rn "experiments/" experiments/*/package.blood ; then
    echo "SEPARATION FAIL: an experiment depends on another experiment" >&2
    exit 1
fi
echo "separation OK"