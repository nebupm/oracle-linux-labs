#!/usr/bin/env bash
# Copy files to or from a lab VM over SSM Session Manager: a thin wrapper on scp.
# Uses .mysshconfig (ProxyCommand = aws ssm start-session); no inbound port is needed.
#
#   ./scripts/scp-login.sh [ol9|ol8] [scp options] <source>... <destination>
#
# The VM defaults to ol9. A path that starts with ':' is on the VM and becomes
# ec2-user@<instance-id>:<path>; every other path is local.
#
#   ./scripts/scp-login.sh ./file.tar :/tmp/            upload to OL9
#   ./scripts/scp-login.sh ol8 -r ./dir :/home/ec2-user/ upload a directory to OL8
#   ./scripts/scp-login.sh ol8 :/var/log/messages ./     download from OL8
#
# All other arguments go to scp unchanged (-r, -p, -P, -v, ...). Exactly one side must be
# remote: the destination, or the sources, but not both and not neither, so a forgotten ':'
# can never silently make a local copy.
# Exit codes: scp's own status; 1 = could not connect, 2 = bad usage.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  echo "Usage: scp-login.sh [ol9|ol8] [scp options] <source>... <destination>" >&2
  echo "       A path starting with ':' is on the VM (e.g. :/tmp/). Default VM: ol9." >&2
}

TARGET="ol9"
case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  ol9 | ol8)
    TARGET="$1"
    shift
    ;;
esac

if [[ $# -lt 2 ]]; then
  echo "A source and a destination are required." >&2
  usage
  exit 2
fi

# Exactly one side is remote: the destination (last argument) xor one or more sources.
# Arguments that start with '-' are scp options, not paths.
DEST_REMOTE=0
SRC_REMOTE=0
LAST=$#
i=0
for a in "$@"; do
  i=$((i + 1))
  [[ "$a" == -* ]] && continue
  if [[ "$a" == :* ]]; then
    if [[ $i -eq $LAST ]]; then DEST_REMOTE=1; else SRC_REMOTE=1; fi
  fi
done
if [[ $((DEST_REMOTE + SRC_REMOTE)) -ne 1 ]] || [[ $DEST_REMOTE -eq 1 && $SRC_REMOTE -eq 1 ]]; then
  echo "Mark exactly one side as the VM with a leading ':' (the destination, or the source(s))." >&2
  usage
  exit 2
fi

if ! ID=$(terraform output -raw "${TARGET}_instance_id" 2> /dev/null) || [[ -z "$ID" ]]; then
  echo "No $TARGET instance found in the Terraform state. Has 'terraform apply' been run?" >&2
  exit 1
fi

PROFILE=$(terraform output -raw profile)
AWS=(aws)
[[ -n "$PROFILE" ]] && AWS+=(--profile "$PROFILE")

if ! "${AWS[@]}" sts get-caller-identity > /dev/null 2>&1; then
  echo "AWS credentials missing or expired (profile: ${PROFILE:-default}). Re-authenticate, e.g. 'aws sso login --profile ${PROFILE:-<profile>}', then retry." >&2
  exit 1
fi

ARGS=()
for a in "$@"; do
  if [[ "$a" == :* ]]; then
    ARGS+=("ec2-user@${ID}${a}")
  else
    ARGS+=("$a")
  fi
done

exec scp -F .mysshconfig -o StrictHostKeyChecking=accept-new "${ARGS[@]}"
