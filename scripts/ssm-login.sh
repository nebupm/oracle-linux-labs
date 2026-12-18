#!/usr/bin/env bash
# Open an interactive shell on a lab VM over SSM Session Manager, as ec2-user.
# No SSH key and no inbound port are needed (needs the session-manager-plugin locally).
#
#   ./scripts/ssm-login.sh [ol9|ol8]     default: ol9
#
# A plain 'aws ssm start-session' lands as ssm-user; this runs 'sudo -i -u ec2-user' so you
# are in the same account (home directory, Podman, venvs) as the SSH sessions.
# Exit codes: 0 = session ended normally, 1 = could not connect, 2 = bad usage.
set -euo pipefail
cd "$(dirname "$0")/.."

TARGET="${1:-ol9}"
case "$TARGET" in
  ol9 | ol8) ;;
  -h | --help)
    echo "Usage: ssm-login.sh [ol9|ol8]   (default: ol9)"
    exit 0
    ;;
  *)
    echo "Unknown VM: $TARGET (use ol9 or ol8)." >&2
    echo "Usage: ssm-login.sh [ol9|ol8]" >&2
    exit 2
    ;;
esac

if ! ID=$(terraform output -raw "${TARGET}_instance_id" 2> /dev/null) || [[ -z "$ID" ]]; then
  echo "No $TARGET instance found in the Terraform state. Has 'terraform apply' been run?" >&2
  exit 1
fi

REGION=$(terraform output -raw region)
PROFILE=$(terraform output -raw profile)
AWS=(aws)
[[ -n "$PROFILE" ]] && AWS+=(--profile "$PROFILE")

if ! "${AWS[@]}" sts get-caller-identity > /dev/null 2>&1; then
  echo "AWS credentials missing or expired (profile: ${PROFILE:-default}). Re-authenticate, e.g. 'aws sso login --profile ${PROFILE:-<profile>}', then retry." >&2
  exit 1
fi

exec "${AWS[@]}" ssm start-session --region "$REGION" --target "$ID" \
  --document-name AWS-StartInteractiveCommand \
  --parameters 'command=["sudo -i -u ec2-user"]'
