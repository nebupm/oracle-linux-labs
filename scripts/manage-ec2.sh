#!/usr/bin/env bash
# Manage the lab EC2 instance: start it, stop it, or show its status.
#
#   ./scripts/manage-ec2.sh --start    start the instance and refresh Terraform state
#   ./scripts/manage-ec2.sh --stop     stop the instance (compute stops billing; disk is kept)
#   ./scripts/manage-ec2.sh --status   show the status (read-only)
#
# Add --instance ol8 to act on the Oracle Linux 8 VM instead (default: ol9).
#
# Exactly one option is required, so a typo can never change the power state.
# Exit codes: 0 = done, 1 = could not complete, 2 = bad usage.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: manage-ec2.sh --start | --stop | --status [--instance ol9|ol8]

  --start    Start the instance, wait until it is running, refresh Terraform state
             (new public IP) and print the SSM connect command.
  --stop     Stop the instance and wait until it is stopped. Compute and the public IP
             stop billing; the disk is kept.
  --status   Show the instance state, status checks and SSM status. Read-only; a
             stopped instance is a normal status (exit 0).
  --instance ol9|ol8
             Which VM to act on. Default: ol9.
  -h, --help Show this help.
EOF
}

# --- Parse arguments: exactly one action ----------------------------------------------
ACTION=""
TARGET="ol9"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --start | --stop | --status)
      if [[ -n "$ACTION" ]]; then
        echo "Only one of --start, --stop or --status may be given." >&2
        usage >&2
        exit 2
      fi
      ACTION="$1"
      ;;
    --instance)
      if [[ $# -lt 2 ]]; then
        echo "--instance needs a value: ol9 or ol8." >&2
        usage >&2
        exit 2
      fi
      TARGET="$2"
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done
case "$TARGET" in
  ol9)
    ID_OUTPUT="instance_id"
    SSM_OUTPUT="ssm_command"
    ;;
  ol8)
    ID_OUTPUT="ol8_instance_id"
    SSM_OUTPUT="ol8_ssm_command"
    ;;
  *)
    echo "Unknown instance: $TARGET (use ol9 or ol8)." >&2
    usage >&2
    exit 2
    ;;
esac
if [[ -z "$ACTION" ]]; then
  echo "An option is required." >&2
  usage >&2
  exit 2
fi

# --- Shared setup ---------------------------------------------------------------------
cd "$(dirname "$0")/.."

if ! ID=$(terraform output -raw "$ID_OUTPUT" 2>/dev/null) || [[ -z "$ID" ]]; then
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

instance_state() {
  "${AWS[@]}" ec2 describe-instances --region "$REGION" --instance-ids "$ID" \
    --query 'Reservations[0].Instances[0].State.Name' --output text
}

# --- Actions --------------------------------------------------------------------------
do_start() {
  local state
  state=$(instance_state)
  if [[ "$state" == "stopping" ]]; then
    echo "Instance is still stopping; waiting for it to stop first..."
    "${AWS[@]}" ec2 wait instance-stopped --region "$REGION" --instance-ids "$ID"
  fi
  "${AWS[@]}" ec2 start-instances --region "$REGION" --instance-ids "$ID" > /dev/null
  "${AWS[@]}" ec2 wait instance-running --region "$REGION" --instance-ids "$ID"

  # Refresh-only: updates state/outputs (new public IP); never changes infrastructure.
  terraform apply -refresh-only -auto-approve > /dev/null

  echo "Started $TARGET ($ID) in $REGION"
  terraform output -raw "$SSM_OUTPUT"
  echo
}

do_stop() {
  "${AWS[@]}" ec2 stop-instances --region "$REGION" --instance-ids "$ID" > /dev/null
  "${AWS[@]}" ec2 wait instance-stopped --region "$REGION" --instance-ids "$ID"
  echo "Stopped $TARGET ($ID) in $REGION"
}

do_status() {
  local state type az launch public_ip private_ip
  read -r state type az launch public_ip private_ip < <(
    "${AWS[@]}" ec2 describe-instances --region "$REGION" --instance-ids "$ID" \
      --query 'Reservations[0].Instances[0].[State.Name,InstanceType,Placement.AvailabilityZone,LaunchTime,PublicIpAddress,PrivateIpAddress]' \
      --output text
  )

  echo "Instance      : $ID ($TARGET)"
  echo "Region / zone : $REGION / $az"
  echo "State         : $state"
  echo "Type          : $type"
  echo "Launched      : $launch"
  echo "Public IP     : ${public_ip/None/-}"
  echo "Private IP    : ${private_ip/None/-}"

  if [[ "$state" != "running" ]]; then
    echo
    echo "Instance is $state: skipping status checks and SSM."
    [[ "$state" == "stopped" ]] && echo "Compute is not billed while stopped; the disk still is. Start it with ./scripts/manage-ec2.sh --start --instance $TARGET"
    return 0
  fi

  local instance_check system_check
  read -r instance_check system_check < <(
    "${AWS[@]}" ec2 describe-instance-status --region "$REGION" --instance-ids "$ID" \
      --query 'InstanceStatuses[0].[InstanceStatus.Status,SystemStatus.Status]' --output text
  ) || true
  echo
  echo "Status checks : instance=${instance_check:-unknown} system=${system_check:-unknown}"

  local ssm_line ping last_ping agent platform platform_version
  ssm_line=$(
    "${AWS[@]}" ssm describe-instance-information --region "$REGION" \
      --filters "Key=InstanceIds,Values=$ID" \
      --query 'InstanceInformationList[0].[PingStatus,LastPingDateTime,AgentVersion,PlatformName,PlatformVersion]' \
      --output text
  )
  if [[ -z "$ssm_line" || "$ssm_line" == "None" ]]; then
    echo "SSM           : not registered (the agent may still be starting; see Troubleshooting in the README)"
  else
    # Split on tabs only: the platform name contains spaces.
    IFS=$'\t' read -r ping last_ping agent platform platform_version <<< "$ssm_line"
    echo "SSM           : $ping (last ping $last_ping)"
    echo "SSM agent     : $agent on $platform $platform_version"
    if [[ "$ping" != "Online" ]]; then
      echo "WARNING: the instance is running but SSM is not Online, so sessions will fail."
    fi
  fi
}

case "$ACTION" in
  --start) do_start ;;
  --stop) do_stop ;;
  --status) do_status ;;
esac
