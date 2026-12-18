#!/usr/bin/env bash
# Open an interactive SSH session to a lab VM over SSM Session Manager.
# Uses .mysshconfig (ProxyCommand = aws ssm start-session); no inbound port is needed.
#
#   ./scripts/ssh-login.sh [ol9|ol8]     default: ol9
#
# Exit codes: 0 = session ended normally, 1 = could not connect, 2 = bad usage.
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="${1:-ol9}"
case "$TARGET" in
  ol9 | ol8) ;;
  -h | --help)
    echo "Usage: ssh-login.sh [ol9|ol8]   (default: ol9)"
    exit 0
    ;;
  *)
    echo "Unknown VM: $TARGET (use ol9 or ol8)." >&2
    echo "Usage: ssh-login.sh [ol9|ol8]" >&2
    exit 2
    ;;
esac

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

exec ssh -F .mysshconfig -o StrictHostKeyChecking=accept-new "ec2-user@${ID}"
