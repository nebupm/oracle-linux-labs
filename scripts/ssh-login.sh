#!/usr/bin/env bash
# Open an interactive SSH session to the lab instance over SSM Session Manager.
# Uses .mysshconfig (ProxyCommand = aws ssm start-session); no inbound port is needed.
set -euo pipefail
cd "$(dirname "$0")/.."

ID=$(terraform output -raw instance_id)

PROFILE=$(terraform output -raw profile)
AWS=(aws)
[[ -n "$PROFILE" ]] && AWS+=(--profile "$PROFILE")

if ! "${AWS[@]}" sts get-caller-identity > /dev/null 2>&1; then
  echo "AWS credentials missing or expired (profile: ${PROFILE:-default}). Re-authenticate, e.g. 'aws sso login --profile ${PROFILE:-<profile>}', then retry." >&2
  exit 1
fi

exec ssh -F .mysshconfig -o StrictHostKeyChecking=accept-new "ec2-user@${ID}"
